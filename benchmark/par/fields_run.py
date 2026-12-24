#!/usr/bin/env python3
"""fields_run.py — whether a block's sliced form (#146) pays against its plain
one, per device and per pattern, with fields.xc's four patterns: drift (one
field written from another, nothing on the host between rounds), driftread
(the same, the host reading a particle after each round), chain (two blocks
in a chain) and wide (a block that uses most of each particle: no sliced form,
the control).

  fields_run.py [--machines mac,linuxgpu,linux,pi,windows] [--sizes 1048576]
                [--xcc NEW_XCC]

Each pattern runs with XC_PAR_SLICE=0 and =1 alternately on each GPU device a
machine has (the Mac's Metal; CUDA and Vulkan on the NVIDIA host; Vulkan on
the other Linux hosts), until the median of the per-pair ratios (sliced over
plain; below 1, the sliced form wins) is decided past or within 3%
(settle.pairs). Each device is measured with arrays kept on the GPU between
runs (the default) and with XC_PAR_RESIDENT=0; CUDA also with XC_PAR_TILES=0.
Hosts come from build.env, as run.py's do. Prints a table and writes
v<version>/fields.json.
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

PATTERNS = ["drift", "driftread", "chain", "wide"]
# machine -> (build.env key or None for this Mac, target, {device: env})
MACHINES = {
    "mac": (None, None, {"metal": {"XC_PAR": "gpu"}}),
    "linuxgpu": ("XTC_LINUX_GPU_HOST", "x86_64", {"cuda": {"XC_PAR": "gpu"},
                                                   "vulkan": {"XC_PAR": "gpu", "XC_PAR_GPU": "vulkan"}}),
    "linux": ("XTC_LINUX_HOST", "x86_64", {"vulkan": {"XC_PAR": "gpu"}}),
    "pi": ("XTC_LINUX_ARM64_HOST", "arm64-linux", {"vulkan": {"XC_PAR": "gpu"}}),
    "windows": ("XTC_WIN_GPU_HOST", "win64", {"vulkan": {"XC_PAR": "gpu", "XC_PAR_GPU": "vulkan"}}),
}
# The settings each device is measured under: name -> env.
SETTINGS = {"kept": {}, "copied": {"XC_PAR_RESIDENT": "0"}}
CUDA_SETTINGS = {"whole": {"XC_PAR_TILES": "0"}}


def run_here(cmd, env):
    """run.py's run_mac, for a command with arguments."""
    common.wait_quiet()
    e = dict(os.environ)
    e.update(env)
    r = subprocess.run(cmd.split(), capture_output=True, text=True, env=e)
    return parrun.parse(r.stdout)


def run_windows(host, cmd, env):
    """run.py's run_windows, for a command with arguments."""
    exe, _, args = cmd.partition(" ")
    sets = "".join("$env:%s='%s'; " % kv for kv in env.items())
    r = subprocess.run(["ssh", host, "%s& '%s' %s" % (sets, exe, args)], capture_output=True, text=True)
    return parrun.parse(r.stdout.replace("\r", ""))


def args_runner(runner, binary, pattern, n, rounds):
    """A runner for one pattern and size: the program takes them as arguments."""
    def run(env):
        got = runner("%s %s %d %d" % (binary, pattern, n, rounds), env)
        if got is None:
            sys.exit("par/fields_run.py: %s %s printed nothing usable" % (binary, pattern))
        return got
    return run


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--machines", default="mac,linuxgpu")
    ap.add_argument("--sizes", default="1048576")
    ap.add_argument("--version", default=common.COMPILER_VERSION)
    ap.add_argument("--xcc", help="measure this compiler instead of the shipped one")
    a = ap.parse_args()
    if a.xcc:
        parrun.XCC = os.path.abspath(a.xcc)
        common.XCC_OVERRIDE = parrun.XCC
    env = common.build_env()
    work = os.path.join(HERE, "build", "fields")
    os.makedirs(work, exist_ok=True)
    sizes = [int(s) for s in a.sizes.split(",")]
    results = {}
    for m in a.machines.split(","):
        key, arch, devices = MACHINES[m]
        if key and not env.get(key):
            continue
        host = env.get(key) if key else None
        exe = os.path.join(work, "fields.%s" % m)
        if arch == "win64":
            exe += ".exe"
            parrun.build("fields", arch, exe, None)
            subprocess.run(["scp", "-q", exe, "%s:fields.exe" % host], check=True)
            binary = ".\\fields.exe"
        else:
            parrun.build("fields", arch, exe, None)
            binary = parrun.stage(host, exe, "fields", "new", common.xcc_path()) if host else exe
        runner = (run_here if not host else
                  (lambda b, e, h=host: run_windows(h, b, e)) if arch == "win64" else
                  (lambda b, e, h=host: parrun.run_linux(h, b, e)))
        for dev, denv in devices.items():
            settings = dict(SETTINGS)
            if dev == "cuda":
                settings.update(CUDA_SETTINGS)
            for sname, senv in settings.items():
                for n in sizes:
                    rounds = 10
                    for p in PATTERNS:
                        rb = args_runner(runner, binary, p, n, rounds)
                        base = dict(denv, **senv)
                        r = settle.ratio(settle.pairs(lambda: rb(dict(base, XC_PAR_SLICE="0")),
                                                      lambda: rb(dict(base, XC_PAR_SLICE="1"))))
                        results.setdefault(m, {}).setdefault(dev, {}).setdefault(sname, {}).setdefault(str(n), {})[p] = r
                        print(m, dev, sname, n, p, json.dumps(r), flush=True)
    outdir = os.path.join(HERE, "v" + a.version)
    os.makedirs(outdir, exist_ok=True)
    with open(os.path.join(outdir, "fields.json"), "w") as fh:
        json.dump(results, fh, indent=1, sort_keys=True)
    print("\n| machine | device | arrays | particles | pattern | sliced / plain | 95% interval | pairs | |")
    print("|---|---|---|---|---|---|---|---|---|")
    for m in results:
        for dev in results[m]:
            for sname in results[m][dev]:
                for n in results[m][dev][sname]:
                    for p, r in results[m][dev][sname][n].items():
                        mark = {"slower": "**slower**", "faster": "faster", "unsettled": "unsettled"}.get(r["verdict"], "")
                        print("| %s | %s | %s | %s | %s | %.3f | %.3f–%.3f | %d | %s |"
                              % (m, dev, sname, n, p, r["ratio"], r["ci_lo"], r["ci_hi"], r["pairs"], mark))


if __name__ == "__main__":
    main()
