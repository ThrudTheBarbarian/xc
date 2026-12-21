#!/usr/bin/env python3
"""defer_run.py — whether a GPU run that defers (returns once submitted) pays,
per device and per pattern (#1692), with defer.xc's four patterns: single (one
block, then a read: what deferring costs with nothing to hide), chain (two
dependent blocks, then a read), overlap (one block, host work, then a read) and
indep (two independent blocks).

  defer_run.py [--machines mac,linuxgpu,linux,pi,windows] [--sizes 1048576,16777216]
               [--compare OLD_XCC] [--xcc NEW_XCC]

Without --compare, each pattern runs with XC_PAR_DEFER=0 and =1 alternately on
each GPU device a machine has (the Mac's Metal; CUDA and Vulkan on the NVIDIA
host; Vulkan on the other Linux hosts), until the median of the per-pair
ratios (deferred over waiting; below 1, deferring wins) is decided past or
within 3% (settle.pairs). With --compare OLD_XCC it compares that compiler's
build with the new one's, each with its default deferral, the same way: the
check that a change to deferral loses nowhere. Hosts come from build.env, as
run.py's do. Prints a table and writes v<version>/defer[-compare-<label>].json.
"""
import argparse
import importlib.util
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import settle  # noqa: E402

# run.py is the par harness: its builds, runners and staging are reused here.
_spec = importlib.util.spec_from_file_location("parrun", os.path.join(HERE, "run.py"))
parrun = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(parrun)
common = parrun.common

PATTERNS = ["single", "chain", "overlap", "indep"]
# machine -> (build.env key or None for this Mac, target, {device: env})
MACHINES = {
    "mac": (None, None, {"metal": {"XC_PAR": "gpu"}}),
    "linuxgpu": ("XTC_LINUX_GPU_HOST", "x86_64", {"cuda": {"XC_PAR": "gpu"},
                                                   "vulkan": {"XC_PAR": "gpu", "XC_PAR_GPU": "vulkan"}}),
    "linux": ("XTC_LINUX_HOST", "x86_64", {"vulkan": {"XC_PAR": "gpu"}}),
    "pi": ("XTC_LINUX_ARM64_HOST", "arm64-linux", {"vulkan": {"XC_PAR": "gpu"}}),
    "windows": ("XTC_WIN_GPU_HOST", "win64", {"vulkan": {"XC_PAR": "gpu", "XC_PAR_GPU": "vulkan"}}),
}


def run_here(cmd, env):
    """run.py's run_mac, for a command with arguments."""
    common.wait_quiet()
    e = dict(os.environ)
    e.update(env)
    r = subprocess.run(cmd.split(), capture_output=True, text=True, env=e)
    return parrun.parse(r.stdout)


def run_windows(host, cmd, env):
    """run.py's run_windows, for a command with arguments: the program's path
    quoted, its arguments after it."""
    exe, _, args = cmd.partition(" ")
    sets = "".join("$env:%s='%s'; " % kv for kv in env.items())
    r = subprocess.run(["ssh", host, "%s& '%s' %s" % (sets, exe, args)], capture_output=True, text=True)
    return parrun.parse(r.stdout.replace("\r", ""))


def args_runner(runner, binary, pattern, n, rounds):
    """A runner for one pattern and size: the program takes them as arguments."""
    def run(env):
        got = runner("%s %s %d %d" % (binary, pattern, n, rounds), env)
        if got is None:
            sys.exit("par/defer_run.py: %s %s printed nothing usable" % (binary, pattern))
        return got
    return run


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--machines", default="mac,linuxgpu,linux,pi")
    ap.add_argument("--sizes", default="1048576,16777216")
    ap.add_argument("--compare", metavar="OLD_XCC", help="compare that compiler's build with the new one's")
    ap.add_argument("--compare-label")
    ap.add_argument("--version", default=common.COMPILER_VERSION)
    ap.add_argument("--xcc", help="measure this compiler instead of the shipped one")
    a = ap.parse_args()
    if a.xcc:
        parrun.XCC = os.path.abspath(a.xcc)
        common.XCC_OVERRIDE = parrun.XCC
    env = common.build_env()
    work = os.path.join(HERE, "build", "defer")
    os.makedirs(work, exist_ok=True)
    old_xcc = os.path.abspath(a.compare) if a.compare else None
    label = a.compare_label or (old_xcc.split("/")[3] if old_xcc and old_xcc.startswith("/opt/xcc/") else "old")
    sizes = [int(s) for s in a.sizes.split(",")]
    results = {}
    for m in a.machines.split(","):
        key, arch, devices = MACHINES[m]
        if key and not env.get(key):
            continue
        host = env.get(key) if key else None
        builds = {}
        for which, xcc in (("new", None),) + ((("old", old_xcc),) if old_xcc else ()):
            exe = os.path.join(work, "defer.%s.%s" % (m, which))
            if arch == "win64":
                exe += ".exe"
                parrun.build("defer", arch, exe, xcc)
                subprocess.run(["scp", "-q", exe, "%s:defer-%s.exe" % (host, which)], check=True)
                builds[which] = ".\\defer-%s.exe" % which
                continue
            parrun.build("defer", arch, exe, xcc)
            builds[which] = parrun.stage(host, exe, "defer", which, xcc or common.xcc_path()) if host else exe
        runner = (run_here if not host else
                  (lambda b, e, h=host: run_windows(h, b, e)) if arch == "win64" else
                  (lambda b, e, h=host: parrun.run_linux(h, b, e)))
        for dev, denv in devices.items():
            for n in sizes:
                rounds = 10 if n <= (1 << 21) else 3
                for p in PATTERNS:
                    if old_xcc:
                        ro = args_runner(runner, builds["old"], p, n, rounds)
                        rn = args_runner(runner, builds["new"], p, n, rounds)
                        r = settle.ratio(settle.pairs(lambda: ro(denv), lambda: rn(denv)))
                    else:
                        rb = args_runner(runner, builds["new"], p, n, rounds)
                        r = settle.ratio(settle.pairs(lambda: rb(dict(denv, XC_PAR_DEFER="0")),
                                                      lambda: rb(dict(denv, XC_PAR_DEFER="1"))))
                    results.setdefault(m, {}).setdefault(dev, {}).setdefault(str(n), {})[p] = r
                    print(m, dev, n, p, json.dumps(r), flush=True)
    outdir = os.path.join(HERE, "v" + a.version)
    os.makedirs(outdir, exist_ok=True)
    name = "defer-compare-%s.json" % label if old_xcc else "defer.json"
    with open(os.path.join(outdir, name), "w") as fh:
        json.dump(results, fh, indent=1, sort_keys=True)
    what = "%s / %s" % (a.version, label) if old_xcc else "deferred / waiting"
    print("\n| machine | device | floats | pattern | %s | 95%% interval | pairs | |" % what)
    print("|---|---|---|---|---|---|---|---|")
    for m in results:
        for dev in results[m]:
            for n in results[m][dev]:
                for p, r in results[m][dev][n].items():
                    mark = {"slower": "**slower**", "faster": "faster", "unsettled": "unsettled"}.get(r["verdict"], "")
                    print("| %s | %s | %s | %s | %.3f | %.3f–%.3f | %d | %s |" % (m, dev, n, p, r["ratio"], r["ci_lo"], r["ci_hi"], r["pairs"], mark))


if __name__ == "__main__":
    main()
