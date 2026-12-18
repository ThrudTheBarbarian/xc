#!/usr/bin/env python3
"""benchmark/par/remote.py — a GPU on another machine (xcd) as a par worker.

Starts `xcd`, the par worker daemon, on the Windows host (XTC_WIN_GPU_HOST in
build.env: its NVIDIA cards through CUDA), then runs benchmarks on this Mac
on the Linux host (XTC_LINUX_HOST) and on the Raspberry Pi 5
(XTC_LINUX_ARM64_HOST: --clients pi, its V3D GPU through Vulkan), each four
ways:

  local    the machine on its own (XC_PAR_REMOTE=none), as `auto` chooses
  remote   the other machine's GPU alone (XC_PAR_WORKERS=remote)
  all      every GPU, the machine's own and the remote one (XC_PAR=gpus)
  auto     `auto`, with the remote one among the sets it measures

Each program is built with -fpar-kernels=all, so the daemon has a kernel form
its GPU takes (PTX for CUDA), and each run starts from empty par settings, so
`auto` measures afresh and pins the daemon's certificate anew. The programs
are the par benchmarks: two that compute much from little data (md5,
mandel_deep), one in between (mandelbrot) and one that moves eight bytes for
every multiply-add (saxpy), where the network costs more than the GPU saves.

The machines are timed only when idle (../run.py's load check), and every
mode's checksum must agree. Writes benchmark/par/v<version>/remote.json and
prints the tables for the performance page.

  python3 benchmark/par/remote.py
  python3 benchmark/par/remote.py --clients mac --bench md5
  python3 benchmark/par/remote.py --xcc compiler/bin/osx/xcc-xc
"""
import argparse
import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import run as common  # noqa: E402

BENCHES = ["md5", "mandel_deep", "mandelbrot", "saxpy"]
_HASHCAT = os.path.join(common.REPO, "apps", "hashcat")
SRC_DIRS = {"md5": _HASHCAT, "md5_mask": _HASHCAT}
REPEATS = 3
XCC = None


def xcc_cmd():
    if XCC:
        return [XCC, "-H", os.path.join(common.REPO, "compiler")] + common.bench_flags(XCC)
    return [common.xcc_path()] + common.xcc_home_args() + common.bench_flags()


def build(src, arch, out, extra=()):
    cmd = xcc_cmd() + ["-O3"] + (["-A", arch] if arch else []) + list(extra) + ["-o", out, src]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit("par/remote.py: %s (%s) does not build:\n%s" % (src, arch or "host", r.stderr))


def parse(out):
    # With XC_PAR_REPORT on, the report lines come first; the result is last.
    lines = [l for l in out.splitlines() if l.strip() and not l.startswith("par:")]
    parts = lines[-1].split() if lines else []
    if len(parts) != 3:
        return None
    return parts[0], int(parts[1]), int(parts[2])


def ssh_hostname(alias):
    """What an ssh alias resolves to, for programs that cannot read ssh's config."""
    r = subprocess.run(["ssh", "-G", alias], capture_output=True, text=True)
    for line in r.stdout.splitlines():
        if line.startswith("hostname "):
            return line.split()[1]
    return alias


class Daemon:
    """xcd on the Windows host, on its default port, with a fresh secret."""

    def __init__(self, host, work, tls):
        self.host = host
        # xcd's own port, 7227: the Windows host admits it on any network
        # profile, where an arbitrary port is admitted only for xcd.exe on a
        # Private network (2026-11-06: its LAN came back as Public, and the
        # Pi's connections were refused).
        self.port = 7227
        self.secret = secrets.token_hex(16)
        exe = os.path.join(work, "xcd.exe")
        build(os.path.join(common.REPO, "compiler", "selfhost", "tools", "xcd.xc"), "win64", exe)
        subprocess.run(["ssh", host, "New-Item -ItemType Directory -Force xcdbench | Out-Null"], check=True)
        subprocess.run(["scp", "-q", exe, "%s:xcdbench/" % host], check=True)
        subprocess.run(["scp", "-q", tls, "%s:xcdbench/libtls.dll" % host], check=True)
        cmd = ("cd xcdbench; $env:XC_PAR_SECRET='%s'; $env:XC_TLS_LIB=\"$PWD\\libtls.dll\"; "
               "$env:XCD_HOME=\"$PWD\\home\"; .\\xcd.exe -port %d -no-mdns" % (self.secret, self.port))
        self.proc = subprocess.Popen(["ssh", host, cmd], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        deadline = time.time() + 60
        while time.time() < deadline:
            line = self.proc.stdout.readline()
            if not line:
                break
            if "xcd: serving" in line:
                print("  " + line.strip(), flush=True)
                return
        sys.exit("par/remote.py: xcd did not start on %s" % host)

    def close(self):
        self.proc.terminate()
        # The ssh session going does not always end the daemon on Windows.
        subprocess.run(["ssh", self.host, "Stop-Process -Name xcd -ErrorAction SilentlyContinue"],
                       capture_output=True)


MODES = [("local", {"XC_PAR_REMOTE": "none"}),
         ("remote", {"XC_PAR_WORKERS": "remote"}),
         ("all", {"XC_PAR": "gpus"}),
         ("auto", {}),
         ("learned", {})]

# A settings directory the runners keep between processes, for "learned":
# auto's choice once one run of the program has measured, not its first run
# (which spends its runs measuring every candidate). Set per call by measure.
_keep = {"dir": None, "fresh": False}


def measure(runner, binary, remote_env):
    out, sums = {}, set()
    for mode, env in MODES:
        e = dict(env)
        if mode != "local":
            e.update(remote_env)
        # A remote mode must really have used the remote GPU: a program that
        # cannot reach the daemon runs on its own devices and says so only in
        # its report, so the report is on and checked.
        if mode != "local":
            e["XC_PAR_REPORT"] = "1"
        best = None
        if mode == "learned":
            # One run of the program measures and learns; it is not counted.
            _keep["dir"] = "learned-%d" % len(_learned_seen)
            _learned_seen.append(binary)
            _keep["fresh"] = True
            if runner(binary, e) is None:
                sys.exit("par/remote.py: %s (learned) printed nothing usable" % binary)
            _keep["fresh"] = False
        for _ in range(REPEATS):
            got = runner(binary, e)
            if got is None:
                sys.exit("par/remote.py: %s (%s) printed nothing usable" % (binary, mode))
            if mode != "local" and not got[3]:
                sys.exit("par/remote.py: %s (%s) did not reach the daemon: %s" % (binary, mode, got[4]))
            # The remote GPU alone must have run every block: a run the daemon
            # turned away ("not now") falls back to the local devices, and the
            # best of eight was then the local GPU's time under this column's
            # name (mandel_deep from the Mac read 50 ms; the 5080 takes 270).
            if mode == "remote" and got[5]:
                sys.exit("par/remote.py: %s (remote) ran a block on this machine: %s" % (binary, got[5]))
            sums.add(got[0])
            if best is None or got[1] < best["best_us"]:
                best = {"best_us": got[1], "first_us": got[2]}
        _keep["dir"] = None
        out[mode] = best
    if len(sums) != 1:
        sys.exit("par/remote.py: %s: the checksums differ between modes: %s" % (binary, sorted(sums)))
    out["checksum"] = sums.pop()
    return out


def run_mac(binary, env):
    common.wait_quiet()
    e = dict(os.environ)
    e.update(env)
    e["XCC_SETTINGS_DIR"] = kept_settings() or fresh_settings()
    e["XC_TLS_LIB"] = tls_lib("arm64", "dylib")
    r = subprocess.run([binary], capture_output=True, text=True, env=e)
    return with_remote(parse(r.stdout), r.stdout + r.stderr)


_settings_n = [0]
_learned_seen = []


def kept_settings():
    """The "learned" mode's directory on this Mac, or None for a fresh one."""
    if _keep["dir"] is None:
        return None
    d = os.path.join(HERE, "build", "remote-settings", _keep["dir"])
    if _keep["fresh"]:
        shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d, exist_ok=True)
    return d


def remote_settings(prefix):
    """The settings directory a run on another host uses, and the shell that
    empties it first: a fresh one per run, or the "learned" mode's kept one."""
    if _keep["dir"] is not None:
        sd = "%s-%s" % (prefix, _keep["dir"])
        return sd, ("rm -rf %s; " % sd) if _keep["fresh"] else ""
    _settings_n[0] += 1
    sd = "%s-%d" % (prefix, _settings_n[0])
    return sd, "rm -rf %s; " % sd


def fresh_settings():
    # Emptied first: the numbers start again at 1 on every invocation, and
    # an earlier invocation's learned choices would decide `auto`.
    _settings_n[0] += 1
    d = os.path.join(HERE, "build", "remote-settings", str(_settings_n[0]))
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    return d


def copy_out(exe, host, dest):
    """The program to another host, with the libRuntime it links (0.9.2)
    beside it, where it looks ($ORIGIN): without it the run took whatever
    libRuntime.so an earlier run had left in that directory."""
    subprocess.run(["scp", "-q", exe, "%s:%s" % (host, dest)], check=True)
    lib = common.runtime_lib_for(exe)
    if lib is not None:
        subprocess.run(["scp", "-q", lib, "%s:%s" % (host, os.path.join(os.path.dirname(dest), "libRuntime.so"))],
                       check=True)


def run_linux(host, binary, env):
    common.wait_quiet(host)
    pre = " ".join("%s=%s" % kv for kv in env.items())
    sd, rm = remote_settings("/tmp/par-remote-settings")
    pre = "%s%s XCC_SETTINGS_DIR=%s" % (rm, pre, sd)
    pre += " XC_TLS_LIB=/tmp/par-remote-libtls-x86.so"
    r = subprocess.run(["ssh", host, "%s %s" % (pre, binary)], capture_output=True, text=True)
    return with_remote(parse(r.stdout), r.stdout + r.stderr)


def run_pi(host, binary, env, tls):
    """As run_linux, on the Pi, with the toolchain's arm64 Linux libtls copied
    beside the program."""
    common.wait_quiet(host)
    pre = " ".join("%s=%s" % kv for kv in env.items())
    sd, rm = remote_settings("/tmp/par-remote-settings")
    pre = "%s%s XCC_SETTINGS_DIR=%s XC_TLS_LIB=%s" % (rm, pre, sd, tls)
    r = subprocess.run(["ssh", host, "%s %s" % (pre, binary)], capture_output=True, text=True)
    return with_remote(parse(r.stdout), r.stdout + r.stderr)


def tls_lib(target, ext="so"):
    """The libtls the compiler under test ships for a target (its 3p tree):
    libtls.<ext>, or the file named for its ABI version, libtls-<major>-<minor>.<ext>,
    the newest when there are several. A program loads it under the plain name,
    so it is copied or named as that wherever it goes."""
    r = subprocess.run(xcc_cmd()[:1] + ["--print-3p-dir"], capture_output=True, text=True)
    d = os.path.join(r.stdout.strip(), "tls", target)
    p = os.path.join(d, "libtls." + ext)
    if r.returncode == 0 and not os.path.exists(p) and os.path.isdir(d):
        vers = [f for f in os.listdir(d) if re.match(r"libtls-\d+-\d+\.%s$" % re.escape(ext), f)]
        vers.sort(key=lambda f: [int(x) for x in re.findall(r"\d+", f)])
        if vers:
            p = os.path.join(d, vers[-1])
    if r.returncode != 0 or not os.path.exists(p):
        sys.exit("par/remote.py: no %s libtls in the compiler's 3p tree (%s)" % (target, p))
    return p


def with_remote(got, text):
    """(checksum, best, first, reached, why, local): reached is whether the
    report shows the daemon as a worker; why, its complaint when not; local,
    a report line of a block run on this machine's own devices, or ""."""
    if got is None:
        return None
    reached = "remote worker remote:" in text
    why = next((l for l in text.splitlines() if "par: remote" in l and ("cannot" in l or "refused" in l or "lost" in l)),
               "no remote worker in the report")
    local = next((l for l in text.splitlines() if re.match(r"par: [^:]+: \d+ items on the (GPU|CPU)", l)), "")
    return got + (reached, why, local)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bench", action="append")
    ap.add_argument("--clients", default="mac,linux")
    ap.add_argument("--version", default=common.COMPILER_VERSION)
    ap.add_argument("--xcc", help="measure this compiler instead of the shipped one")
    a = ap.parse_args()
    global XCC
    XCC = a.xcc
    if XCC:
        common.XCC_OVERRIDE = os.path.abspath(XCC)
    env = common.build_env()
    gpu_host = env.get("XTC_WIN_GPU_HOST")
    if not gpu_host:
        sys.exit("par/remote.py: no XTC_WIN_GPU_HOST in build.env (the machine whose GPU is served)")
    work = os.path.join(HERE, "build")
    os.makedirs(work, exist_ok=True)
    # Every libtls a run needs, found before the daemon starts, so a missing
    # one stops the run without leaving the daemon behind.
    clients = a.clients.split(",")
    tls = {"win64": tls_lib("win64", "dll")}
    if "mac" in clients:
        tls["arm64"] = tls_lib("arm64", "dylib")
    if "linux" in clients and env.get("XTC_LINUX_HOST"):
        tls["x86_64"] = tls_lib("x86_64")
        subprocess.run(["scp", "-q", tls["x86_64"], "%s:/tmp/par-remote-libtls-x86.so" % env["XTC_LINUX_HOST"]],
                       check=True)
    if "pi" in clients:
        tls["linux-arm64"] = tls_lib("linux-arm64")
    pi = env.get("XTC_LINUX_ARM64_HOST") if "pi" in clients else None
    if "pi" in clients and not pi:
        sys.exit("par/remote.py: --clients pi needs XTC_LINUX_ARM64_HOST in build.env")
    if pi:
        subprocess.run(["scp", "-q", tls["linux-arm64"], "%s:/tmp/par-remote-libtls.so" % pi], check=True)
    daemon = Daemon(gpu_host, work, tls["win64"])
    remote_env = {"XC_PAR_REMOTE": "%s:%d" % (ssh_hostname(gpu_host), daemon.port), "XC_PAR_SECRET": daemon.secret}
    results = {}
    try:
        for name in a.bench or BENCHES:
            src = os.path.join(SRC_DIRS.get(name, HERE), name + ".xc")
            results[name] = {}
            if "mac" in clients:
                exe = os.path.join(work, name + ".remote")
                build(src, None, exe, ["-fpar-kernels=all"])
                results[name]["mac"] = measure(run_mac, exe, remote_env)
            if "linux" in clients and env.get("XTC_LINUX_HOST"):
                host = env["XTC_LINUX_HOST"]
                exe = os.path.join(work, name + ".remote.x86")
                build(src, "x86_64", exe, ["-fpar-kernels=all"])
                copy_out(exe, host, "/tmp/par-remote-" + name)
                results[name]["linux"] = measure(lambda b, e: run_linux(host, b, e), "/tmp/par-remote-" + name,
                                                 remote_env)
            if pi:
                exe = os.path.join(work, name + ".remote.pi")
                build(src, "arm64-linux", exe, ["-fpar-kernels=all"])
                copy_out(exe, pi, "/tmp/par-remote-" + name)
                results[name]["pi"] = measure(lambda b, e: run_pi(pi, b, e, "/tmp/par-remote-libtls.so"),
                                              "/tmp/par-remote-" + name, remote_env)
            print(name, json.dumps(results[name]), flush=True)
    finally:
        daemon.close()
    outdir = os.path.join(HERE, "v" + a.version)
    os.makedirs(outdir, exist_ok=True)
    # A run of some clients (--clients pi) adds to the file rather than
    # replacing the others' figures.
    path = os.path.join(outdir, "remote.json")
    merged = {}
    if os.path.exists(path):
        with open(path) as fh:
            merged = json.load(fh)
    for name, by_client in results.items():
        merged.setdefault(name, {}).update(by_client)
    with open(path, "w") as fh:
        json.dump(merged, fh, indent=1, sort_keys=True)
    print(table(results))


def ms(us):
    return "%.1f" % (us / 1000.0) if us < 100000 else "%.0f" % (us / 1000.0)


def table(results):
    names = {"mac": "Apple M4 Max (Metal) using the Windows host's RTX 5080 over the network",
             "linux": "Ryzen 9 9955HX with its integrated Radeon (Vulkan) using the Windows host's RTX 5080",
             "pi": "Raspberry Pi 5 with its V3D GPU (Vulkan) using the Windows host's RTX 5080"}
    lines = []
    for m in ("mac", "linux", "pi"):
        rows = [(n, r[m]) for n, r in results.items() if m in r]
        if not rows:
            continue
        lines.append("\n**%s** (ms, best of eight runs)\n" % names[m])
        lines.append("| benchmark | this machine | the remote GPU | every GPU | `auto`, first run | `auto`, once learned |")
        lines.append("|---|---|---|---|---|---|")
        for n, r in rows:
            lines.append("| %s | %s | %s | %s | %s | %s |" % (n, ms(r["local"]["best_us"]), ms(r["remote"]["best_us"]),
                                                         ms(r["all"]["best_us"]), ms(r["auto"]["best_us"]),
                                                         ms(r["learned"]["best_us"]) if "learned" in r else "–"))
    return "\n".join(lines)


if __name__ == "__main__":
    main()
