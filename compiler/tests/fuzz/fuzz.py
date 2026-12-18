#!/usr/bin/env python3
"""
Differential fuzzer for the xtc compiler.

Generates random *valid, UB-free, deterministic, integer-only* xtc programs,
compiles + runs each on all live backends (arm64, xt6502, m68k, wasm32, and
opt-in arm9 / x86-64 / win64), and flags any disagreement, crash, hang, or
compile-divergence. No reference oracle is needed: the backends must agree with
each other.

Integer-only FOR NOW — xt6502's software float legitimately differs from IEEE,
so a float divergence wouldn't be a real bug. i64/u64 ARE in the set: every live
target implements them (private:docs/Design/int64.md), so they must agree.

A construct only belongs in the generator once every backend is known to agree
on it — `tests/fuzz/probe.py <file.xc>` runs a hand-written program across the
same backend set and is how that gets established.

A backend is named `<backend>` or `<backend>@<opt>` — the SAME backend at two
optimisation levels is a legitimate differential pair, and a sharp one: nearly
every recent change is in the shared IR optimiser (vectoriser, slot colouring,
reduction recognisers), so `arm64@0` vs `arm64@3` isolates an optimiser bug from
a backend bug with no second target involved.

Usage:
  python3 tests/fuzz/fuzz.py [-n COUNT] [--start SEED]
                             [--only arm64,xt6502,m68k] [--opt 0,3] [-v]
Findings (a generated program + each backend's output) are saved under
tests/fuzz/findings/<seed>/.
"""
import argparse, os, random, re, subprocess, sys, tempfile, shutil


def _load_build_env():
    """Export build.env values (repository root) that the environment does not set."""
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "build.env")
    if not os.path.isfile(path):
        return
    with open(path) as fh:
        for line in fh:
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            name, value = line.split("=", 1)
            if value and not os.environ.get(name):
                os.environ[name] = value


_load_build_env()

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
BIN  = os.path.join(ROOT, "bin", "osx" if sys.platform == "darwin" else "linux")
# XCC=<compiler> runs another compiler (bin/<plat>/xcc-xc, the self-hosted one).
XCC  = os.environ.get("XCC") or os.path.join(BIN, "xcc")
# XCC2=<compiler> builds every variant a second time with that compiler, so the
# port and the reference are compared on the same program (labels end in /2).
XCC2 = os.environ.get("XCC2")
FIND = os.path.join(os.path.dirname(os.path.abspath(__file__)), "findings")

# ── backend definitions ────────────────────────────────────────────────────
# builder(src, out, opt) -> (compile argv, run argv, artifact to check for)
def _arm64(src, out, o):
    return ([XCC, "-A", "arm64", f"-O{o}", src, "-o", out], [out], out)
def _xt6502(src, out, o):
    return ([XCC, "-m", "xt", f"-O{o}", src, "-o", out],
            [f"{BIN}/xcc-sim-6502", "-m", "xt", "-d", out], out)
def _m68k(src, out, o):
    return ([XCC, "-A", "68030", "-mhard-float", f"-O{o}", src, "-o", out],
            # --cpu 68030 REQUIRED: the code is built for -A 68030 and uses
            # 68020+ scaled-index addressing (An,Xn*2); the simulator defaults to
            # a 68000 core, which silently drops the scale and mis-reads every
            # array-in-a-loop. (XTCorpusSweep passes it too.)
            [f"{BIN}/xcc-sim-68k", "--cpu", "68030", "-d", out], out)

# wasm32: the in-house pipeline emits <out>.wasm plus an <out>.js loader that
# Node runs. Local and cheap, so it belongs in the default set.
NODE = os.environ.get("XTC_NODE", "node")
def _wasm32(src, out, o):
    return ([XCC, "-q", "-A", "wasm32", f"-O{o}", src, "-o", out],
            [NODE, out + ".js"], out + ".js")

# arm9/XTOS: compiled to a .so and run under qemu via the loader's hosttest
# kernel. EXPENSIVE (a full kernel boot per program) — opt-in only.
ARM9_SYS = os.environ.get("XTC_ARM9_SYSROOT", "")
def _arm9(src, out, o):
    kernel = os.path.join(ARM9_SYS, "freertos-hosttest.elf")
    run = (f"printf 'runhost {out}\\nexit\\n' | "
           f"qemu-system-arm -M xilinx-zynq-a9 -display none -no-reboot -m 1024 "
           f"-chardev stdio,id=sh0 -semihosting-config enable=on,target=native,chardev=sh0 "
           f"-kernel {kernel} 2>/dev/null | sed -e '1,/XTOS shell/d' | sed 's/^xtos\\$ //' "
           f"| sed -e '/^bye$/,$d' | grep -v '^\\[net\\]' | sed 's/\\r$//' | sed -e '/^$/d'")
    return ([XCC, "-q", "-A", "arm9", f"-O{o}", "-L", ARM9_SYS, src, "-o", out],
            ["/bin/sh", "-c", run], out)
# x86-64 Linux, built two ways and run on a Linux host. Pairing these two is the
# sharpest check the fuzzer can make of the self-hosted toolchain: the compiler
# is byte-identical up to the .s, so ANY divergence is in XAX86_64Assembler or
# XTElfWriter and nowhere else. (Pairing self-host against arm64 instead would
# also catch backend bugs, which is useful but does not isolate.)
X86_HOST = os.environ.get("XTC_LINUX_HOST", "")

def _x86_remote_run(out):
    # On an x86-64 Linux host itself (XTC_LINUX_HOST unset or "local"), the
    # program just runs here.
    if X86_HOST in ("", "local") and sys.platform.startswith("linux"):
        return [out]
    # The program's own work dir in the name too: programs tested in parallel
    # (-j) share the pid and the file name, and one's cleanup removed the
    # other's binary before it ran.
    remote = f"/tmp/xtc-fuzz-{os.getpid()}-{os.path.basename(os.path.dirname(out))}-{os.path.basename(out)}"
    return ["/bin/sh", "-c",
            f"scp -q -o BatchMode=yes {out} {X86_HOST}:{remote} && "
            f"ssh -o BatchMode=yes {X86_HOST} 'chmod +x {remote}; {remote}; "
            f"__rc=$?; rm -f {remote}; exit $__rc'"]

def _x86cc(src, out, o): return ([XCC, "-A", "x86_64", f"-O{o}", src, "-o", out],
                                 _x86_remote_run(out), out)
def _x86sh(src, out, o): return ([XCC, "-A", "x86_64", "--self-host", f"-O{o}", src, "-o", out],
                                 _x86_remote_run(out), out)

# Windows, built self-hosted (XTPEWriter) and run under Wine — LOCAL, no ssh, so
# far cheaper per program than the x86 legs. `win64sh` against `arm64` hunts
# backend bugs; against `x86sh` it isolates the PE container from the ELF one
# (same encoder, same generated .s, only the writer differs).
WINE = os.environ.get("XTC_WINE", "/opt/homebrew/bin/wine")
if not os.path.exists(WINE):
    _w = shutil.which("wine")
    if _w: WINE = _w
def _win64_run(out):    return [WINE, out]
def _win64sh(src, out, o): return ([XCC, "-A", "win64", "--self-host", f"-O{o}", src, "-o", out],
                                   _win64_run(out), out)
def _win64cc(src, out, o): return ([XCC, "-A", "win64", f"-O{o}", src, "-o", out],
                                   _win64_run(out), out)

BACKENDS = {"arm64": (_arm64, ".out"), "xt6502": (_xt6502, ".xex"), "m68k": (_m68k, ".prg"),
            "wasm32": (_wasm32, ".wasm32"), "arm9": (_arm9, ".so"),
            "x86cc": (_x86cc, ".x86cc"), "x86sh": (_x86sh, ".x86sh"),
            "win64sh": (_win64sh, ".w64sh.exe"), "win64cc": (_win64cc, ".w64cc.exe")}
# Backends whose per-program cost is a network round trip or a kernel boot —
# excluded from the default set and given a longer run timeout.
SLOW = {"x86cc", "x86sh", "arm9"}

def parse_spec(spec, default_opt):
    """'arm64' / 'arm64@0' -> (backend, opt) or None if the backend is unknown."""
    name, _, o = spec.partition("@")
    if name not in BACKENDS: return None
    return (name, o if o else default_opt)

# ── the integer type model ─────────────────────────────────────────────────
# (name, bit-width, signed). The print path casts every value to u32/%lu so a
# single uniform format covers all widths (and also exercises the widening cast);
# a 64-bit value prints as its two u32 halves, since %lu is 32-bit by contract.
NARROW = [("u8",8,False),("i8",8,True),("u16",16,False),("i16",16,True),
          ("u32",32,False),("i32",32,True)]
WIDE   = [("i64",64,True),("u64",64,False)]
# Element types for a LOCAL array and for the vector-shaped loops. Narrow on
# purpose in both cases: a 64-bit local array blows the xt6502 frame budget on
# its own, and the vector loops exist to feed the auto-vectoriser, which works
# on the narrow lane widths.
VEC_TYPES = NARROW

# --nest: steer every program toward deep loop nests with break, continue and
# early return (#1713, #1719). Off by default, and it draws nothing from the
# seed's generator when off, so every seed without it is the program it was.
NEST = False

class Gen:
    def __init__(self, rng):
        self.useNest = NEST
        self.nestfns = []      # (name, nparams) — i32 functions with nests and early returns
        self.divzero = False   # a divisor may be 0: the run may stop with exit 70 (#1030)
        self.rng = rng
        # ── per-seed feature dice ──────────────────────────────────────────
        # Every construct behind a die is generated by only SOME seeds. Two
        # reasons: a program that used every feature at once would blow the
        # xt6502 frame budget (119 bytes) on nearly every seed and be skipped
        # entirely, and a smaller program delta-debugs to a smaller repro.
        self.p64      = rng.choice([0.0, 0.0, 0.0, 0.15, 0.3])  # 64-bit types
        # FUZZ_P64=<p> gives every seed 64-bit types at that rate (the draw
        # above is still taken, so a seed's program is otherwise the same).
        if os.environ.get("FUZZ_P64"):
            self.p64 = float(os.environ["FUZZ_P64"])
        # Feature dice, one per feature family, as p64 is (private:docs/Design/
        # fuzzer-upgrade.md). FUZZ_FEATURES=a,b turns those on for every seed,
        # and no-a turns one off.
        self.f_casts = rng.random() < 0.7         # tier 1: explicit width casts
        self.f_exc = rng.random() < 0.5           # tier 2: throws/try/catch/defer + live count
        self.f_float = rng.random() < 0.5         # tier 3: f16/bf16/f32/f64 (IEEE targets only)
        self.f_par = rng.random() < 0.4           # tier 4: par blocks against their serial loop
        self.f_tensor = rng.random() < 0.4        # tier 4b: tensors against scalar loops
        self.f_lib = rng.random() < 0.5           # tier 5: Array, String, statics, sizeof, tuples, big frames
        forced = set(filter(None, os.environ.get("FUZZ_FEATURES", "").split(",")))
        for f in ("casts", "exc", "float", "par", "tensor", "lib"):
            if f in forced: setattr(self, "f_" + f, True)
            if "no-" + f in forced: setattr(self, "f_" + f, False)
        self.fvars = []            # (name, float type) — tier 3's float locals in main
        self.in_par = False        # generating a par body: plain integer expressions only
        self.npar = 0
        self.nten = 0
        self.throwers = []         # (name, nparams) of the generated `throws` functions
        self.errclasses = []       # (name, superclass or None)
        self.useVec   = rng.random() < 0.55   # vectoriser-shaped global loops
        self.useForIn = rng.random() < 0.55   # for-in (array / range / slice)
        self.useProto = rng.random() < 0.35   # protocols + optional methods
        self.useBound = rng.random() < 0.35   # bound methods (^)
        self.useWeak  = rng.random() < 0.35   # weak ivars / globals
        self.useDeep  = rng.random() < 0.35   # 3+ level inheritance chains
        self.useObjFn = rng.random() < 0.35   # object args / object returns
        self.useGArr  = rng.random() < 0.40   # global class-pointer arrays
        self.n = 0
        self.funcs = []        # (name, ty, nparams) — all params + return share `ty`
        self.struct_types = [] # (typename, [(fieldname, ty), ...])
        self.arrays = []       # (name, elemTy, size)
        self.struct_vars = []  # (name, typename, [(fieldname, ty), ...])
        self.ptrs = []         # (name, pointeeTy)
        self.struct_makers = {}    # typename -> maker function name (builds + returns it)
        self.struct_consumers = [] # (funcname, typename, retTy) — takes a struct by value
        self.multiret = []         # (name, ty, nparams) — returns TWO values of ty
        self.struct_arrays = []    # (name, typename, size, [(fieldname, ty), ...])
        self.globals = []          # (name, ty) — module-level globals (absolute addressing)
        self.array_ptrs = []       # (name, arrayName, baseIdx, elemTy, size) — &arr[i]
        self.classes = []          # (name, [(ivar, ty), ...], mixRetTy) — class defs
        self.objects = []          # (name, className, ivars, mixRetTy) — live heap objects
        self.hierarchies = []      # (base, baseIvars, vgetRetTy, [derivedNames]) — inheritance
        self.base_refs = []        # (name, base, baseIvars, vgetRetTy) — base* = new Derived()
        self.tracked = []          # (className, strongChildOrNone) — dealloc-counting classes
        self.dcounters = []        # global counter names (dc0, dc1, ...) — one per tracked class
        self.garrays = []          # (name, elemTy, size) — module-level scalar arrays
        self.protos = []           # (name, [(method, retTy, optional)]) — protocol defs
        self.proto_impls = []      # (className, protoName, methods) — conforming classes
        self.proto_refs = []       # (varName, protoName, methods) — protocol-typed pointers
        self.chains = []           # ([classNames...], ivars, whoRetTy) — deep inheritance
        self.chain_refs = []       # (varName, rootClass, ivars, whoRetTy)
        self.bmethods = []         # (varName, typedefName, retTy, nparams)
        self.objfns = []           # (fnName, className, retTy) — takes an object, returns a scalar
        self.objmakers = []        # (fnName, className, ivars, mixRetTy) — returns an object
        self.weakers = []          # (obsClass, targetClass) — weak-ivar observer classes
        self.typedefs = []         # `typedef` lines a body needed (hoisted to module scope)

    def ty(self):
        """A random scalar type. 64-bit types appear only on the seeds whose
        dice enabled them (they are the widest, slowest and frame-hungriest)."""
        r = self.rng
        if self.p64 and r.random() < self.p64: return r.choice(WIDE)
        return r.choice(NARROW)

    def fresh(self, scope, ty):
        nm = f"v{self.n}"; self.n += 1; scope.append((nm, ty)); return nm

    def ptr_off(self, base, size):
        # a signed element offset k s.t. base+k stays in [0, size) — UB-free
        k = self.rng.randint(-base, size - 1 - base)
        return f"+ (i16){k}" if k >= 0 else f"- (i16){-k}"

    def lit(self, ty):
        w, signed = ty[1], ty[2]
        lo, hi = (-(1 << (w-1)), (1 << (w-1)) - 1) if signed else (0, (1 << w) - 1)
        return str(self.rng.randint(lo, hi))

    # an expression of result type `ty` over the variables in `scope`
    def expr(self, scope, ty, depth):
        r = self.rng
        if depth <= 0 or r.random() < 0.30:
            # leaf: scalar var, array element, struct field, ptr deref, or literal
            same = [v for v in scope if v[1] == ty]
            arrs = [a for a in self.arrays if a[1] == ty]
            sfields = [p for s in self.struct_vars
                       for p, fty in self.struct_leaves(s[0], s[2]) if fty == ty]
            sfields += [p for a in self.struct_arrays for i in range(a[2])
                        for p, fty in self.struct_leaves(f"{a[0]}[{i}]", a[3]) if fty == ty]
            ptrs = [p for p in self.ptrs if p[1] == ty]
            aptrs = [ap for ap in self.array_ptrs if ap[3] == ty]
            # object ivar reads (o.iv) and mix() dispatch of matching type
            oivs = [(o[0], iv[0]) for o in self.objects for iv in o[2] if iv[1] == ty]
            omix = [o[0] for o in self.objects if o[3] == ty]
            # base-ref inherited-ivar reads (br.b) and virtual vget() dispatch
            brivs = [(b[0], iv[0]) for b in self.base_refs for iv in b[2] if iv[1] == ty]
            brvget = [b[0] for b in self.base_refs if b[3] == ty]
            glbs = [g[0] for g in self.globals if g[1] == ty]
            garrs = [a for a in self.garrays if a[1] == ty]
            # deep-chain virtual dispatch, protocol dispatch, bound-method calls
            chrefs = [c for c in self.chain_refs if c[3] == ty]
            chivs  = [(c[0], iv[0]) for c in self.chain_refs for iv in c[2] if iv[1] == ty]
            prefs  = [(p[0], m) for p in self.proto_refs for m in p[2]
                      if m[1] == ty and not m[2]]         # required methods only
            bms    = [b for b in self.bmethods if b[2] == ty and b[3] == 0]
            objfns = [f for f in self.objfns if f[2] == ty
                      and any(o[1] == f[1] for o in self.objects)]
            # consumers callable here: a struct var of the consumer's type exists
            svtypes = {s[1] for s in self.struct_vars}
            cons = [c for c in self.struct_consumers if c[2] == ty and c[1] in svtypes]
            choices = []
            if same:    choices += [("var",) ] * 4
            if glbs:    choices += [("glb",) ] * 2
            if arrs:    choices += [("arr",) ] * 2
            if garrs:   choices += [("garr",)] * 2
            if sfields: choices += [("fld",) ] * 2
            if cons:    choices += [("con",) ] * 2
            if ptrs:    choices += [("ptr",) ] * 1
            if aptrs:   choices += [("aptr",)] * 2
            if oivs:    choices += [("oiv",) ] * 2
            if omix:    choices += [("omix",)] * 1
            if brivs:   choices += [("briv",)] * 2
            if brvget:  choices += [("brvget",)]* 1
            if chivs:   choices += [("chiv",)] * 2
            if chrefs:  choices += [("chwho",)]* 1
            if prefs:   choices += [("pcall",)]* 2
            if bms:     choices += [("bcall",)]* 2
            if objfns:  choices += [("objfn",)]* 1
            choices += [("lit",)]
            if self.in_par:   # a par body: no objects, calls, pointers or struct consumers
                choices = [c for c in choices if c[0] in ("var", "glb", "arr", "garr", "lit")]
            kind = r.choice(choices)[0]
            if kind == "var": return r.choice(same)[0]
            if kind == "glb": return r.choice(glbs)
            if kind == "garr":
                a = r.choice(garrs); i = r.randint(0, a[2]-1); return f"{a[0]}[{i}]"
            if kind == "chiv":
                on, ivn = r.choice(chivs); return f"{on}.{ivn}"
            if kind == "chwho":
                return f"({r.choice(chrefs)[0]}.who())"
            if kind == "pcall":
                pv, m = r.choice(prefs); return f"({pv}.{m[0]}())"
            if kind == "bcall":
                # a `^` is falsy when its receiver died — the guard is the point
                b = r.choice(bms); return f"(({b[0]}) ? {b[0]}() : ({ty[0]})0)"
            if kind == "objfn":
                f = r.choice(objfns)
                o = r.choice([o for o in self.objects if o[1] == f[1]])
                return f"{f[0]}({o[0]})"
            if kind == "oiv":
                on, ivn = r.choice(oivs); return f"{on}.{ivn}"
            if kind == "omix":
                return f"({r.choice(omix)}.mix())"
            if kind == "briv":
                on, ivn = r.choice(brivs); return f"{on}.{ivn}"
            if kind == "brvget":
                return f"({r.choice(brvget)}.vget())"
            if kind == "aptr":
                nm, arr, base, ety, size = r.choice(aptrs)
                return f"(*({nm} {self.ptr_off(base, size)}))"
            if kind == "arr":
                a = r.choice(arrs); i = r.randint(0, a[2]-1); return f"{a[0]}[{i}]"
            if kind == "fld":
                return r.choice(sfields)
            if kind == "con":
                cn, tn, _ = r.choice(cons)
                sv = r.choice([s for s in self.struct_vars if s[1] == tn])
                return f"{cn}({sv[0]})"
            if kind == "ptr": return f"(*{r.choice(ptrs)[0]})"
            if scope and r.random() < 0.3:  return f"({ty[0]}){r.choice(scope)[0]}"
            return f"({ty[0]}){self.lit(ty)}"
        if self.fvars and not self.in_par and r.random() < 0.06:  # a float converted
            # A float beyond the integer type's range saturates to its end and
            # a NaN gives 0 on every CPU target (owner ruling 2026-12-01), so
            # half the conversions take the value as it comes. The other half
            # clamp it into [-100, 100] first, which keeps ordinary in-range
            # results common. par bodies stay clamped until the GPUs follow.
            fe = self.fexpr(scope, r.choice(self.FTYPES), depth - 1)
            if r.random() < 0.5:
                return f"({ty[0]})((f64)({fe}))"
            return f"({ty[0]})(fin((f64)({fe})))"
        if self.f_casts and r.random() < 0.16:
            e = self.cast_expr(scope, ty, depth)
            if e is not None:
                return e
        callable_ = [] if self.in_par else [f for f in self.funcs if f[1] == ty]
        if callable_ and r.random() < 0.25:
            nm, fty, npar = r.choice(callable_)
            args = ", ".join(self.expr(scope, fty, depth-1) for _ in range(npar))
            return f"{nm}({args})"
        # Mixed-width arithmetic (spec §3.1: mixed-width operands widen, same-
        # width wraps). Restricted to +,-,*,&,|,^ so it stays UB-free whatever
        # widths the operands take; result cast back to `ty`.
        if r.random() < 0.18:
            mop = r.choice(["+", "-", "*", "&", "|", "^"])
            t1 = self.ty(); t2 = self.ty()
            a = self.expr(scope, t1, depth-1); b = self.expr(scope, t2, depth-1)
            return f"({ty[0]})({a} {mop} {b})"
        if r.random() < 0.10:                    # ternary (spec §4.1 level 14)
            return (f"(({self.cond(scope)}) ? ({self.expr(scope, ty, depth-1)}) "
                    f": ({self.expr(scope, ty, depth-1)}))")
        if r.random() < 0.06:                    # unary
            u = r.choice(["-", "~"])
            return f"({ty[0]})({u}({self.expr(scope, ty, depth-1)}))"
        if r.random() < 0.06:                    # a bool folded back into the width
            return f"({ty[0]})({self.cond(scope)})"
        op = r.choice(["+","-","*","/","%","&","|","^","<<",">>","<:",":>"])
        a = self.expr(scope, ty, depth-1)        # both operands `ty` ⇒ result `ty`
        b = self.expr(scope, ty, depth-1)        # (same-width, no promotion)
        # divisor != 0, except now and then: an integer divide by zero stops an
        # xc program with exit 70 and its site on every target (#1030), which
        # every target and both compilers must then agree on (run(): DIVZERO).
        if op in ("/","%"):
            if r.random() < 1.0 / 16:
                self.divzero = True
                return f"({a} {op} {b})"
            return f"({a} {op} ({b} | ({ty[0]})1))"
        # shift/rotate distance in range
        if op in ("<<",">>","<:",":>"): return f"({a} {op} ({b} & ({ty[0]}){ty[1]-1}))"
        return f"({a} {op} {b})"

    # Tier 1: explicit casts between widths and signedness, the shape of #857
    # (a 64-bit value truncated, then widened) and #868 (a constant reaching
    # its use through extensions). Every cast is defined on every target, so
    # any disagreement is a compiler bug.
    def cast_expr(self, scope, ty, depth):
        r = self.rng
        k = r.random()
        if k < 0.40:                              # a chain: (ty)(t1)(t2)(e of t3)
            chain = [self.ty() for _ in range(r.randint(1, 3))]
            inner = self.ty()
            e = self.expr(scope, inner, depth - 1)
            for t in reversed(chain):
                e = f"({t[0]})({e})"
            return f"({ty[0]})({e})"
        if k < 0.60:                              # a literal through casts
            inner = self.ty()
            e = f"({inner[0]}){self.lit(inner)}"
            for t in [self.ty() for _ in range(r.randint(1, 3))]:
                e = f"({t[0]})({e})"
            return f"({ty[0]})({e})"
        if k < 0.80:                              # a ternary whose arms meet in another width
            tc = self.ty()
            a = self.expr(scope, self.ty(), depth - 1)
            b = (f"({tc[0]})({self.cond(scope)})" if r.random() < 0.3
                 else f"({tc[0]})({self.expr(scope, self.ty(), depth - 1)})")
            return f"({ty[0]})(({self.cond(scope)}) ? ({tc[0]})({a}) : {b})"
        # a comparison used as a number, beside another value
        t2 = self.ty()
        return (f"({ty[0]})((({t2[0]})({self.cond(scope)})) "
                f"{r.choice(['+', '-', '&', '|', '^'])} ({self.expr(scope, t2, depth - 1)}))")

    # Tier 3: floats. Every operation here is defined on an IEEE target —
    # division by zero gives an infinity or a NaN, a float beyond an integer's
    # range saturates and a NaN gives 0 (types.md) — and the default goal is
    # accuracy, which fuses nothing, so every IEEE back end must agree bit for
    # bit. xt6502's software float is not IEEE: float programs leave it out.
    FTYPES = ["f32", "f32", "f64", "f64", "f16", "bf16"]
    FMAX = {"f16": 60000, "bf16": 10 ** 30, "f32": 10 ** 30, "f64": 10 ** 200}

    def flit(self, fty):
        r = self.rng
        k = r.random()
        if k < 0.15:   v = r.choice(["0.0", "1.0", "0.5", "2.0", "-1.0", "-0.0", "3.0"])
        elif k < 0.5:  v = f"{r.randint(0, 999)}.{r.randint(0, 9999):04d}"
        elif k < 0.75: v = f"0.{'0' * r.randint(0, 6)}{r.randint(1, 99999)}"
        else:
            hi = min(self.FMAX[fty], 10 ** r.randint(3, 30))
            v = f"{r.randint(1, hi)}.{r.randint(0, 99)}"
        if r.random() < 0.3 and not v.startswith("-"):
            v = "-" + v
        return f"({fty})({v})"

    def fexpr(self, scope, fty, depth):
        r = self.rng
        if depth <= 0 or r.random() < 0.3:
            same = [v for v, t in self.fvars if t == fty]
            other = [(v, t) for v, t in self.fvars if t != fty]
            k = r.random()
            if same and k < 0.45: return r.choice(same)
            if other and k < 0.6:
                v, t = r.choice(other); return f"({fty})({v})"
            if scope and k < 0.75:                  # an integer converted
                ity = self.ty()
                return f"({fty})({self.expr(scope, ity, 1)})"
            return self.flit(fty)
        k = r.random()
        if k < 0.08:
            return f"(-({self.fexpr(scope, fty, depth - 1)}))"
        op = r.choice(["+", "-", "*", "*", "/"])
        return f"({self.fexpr(scope, fty, depth - 1)} {op} {self.fexpr(scope, fty, depth - 1)})"

    def fcond(self, scope):
        r = self.rng
        fty = r.choice([t for _, t in self.fvars])
        return (f"({self.fexpr(scope, fty, 2)} {r.choice(['<', '>', '<=', '>=', '==', '!='])} "
                f"{self.fexpr(scope, fty, 2)})")

    def st_fassign(self, scope, ind, depth):
        r = self.rng
        v, fty = r.choice(self.fvars)
        if r.random() < 0.25:
            return [f"{ind}{v} {r.choice(['+=', '-=', '*='])} {self.fexpr(scope, fty, 2)};"]
        return [f"{ind}{v} = {self.fexpr(scope, fty, 3)};"]

    # Tier 4: par blocks. Each block is paired with the same loop run
    # serially into a second copy; a difference prints PARDIFF, a finding even
    # where every target agrees. Integer arithmetic only, so a reduction's
    # result does not depend on how the work was split. Bodies hold to par's
    # rules: the index, captured scalars (read-only) and global arrays.
    def gen_par(self, scope):
        r = self.rng
        U32 = ("u32", 32, False)
        out = []; pre = []
        captured = [v for v in scope if v[1][1] <= 32]   # read-only inside
        for _ in range(r.randint(1, 3)):
            k = self.npar; self.npar += 1
            n = r.choice([64, 1000, 5000, 100000])
            shape = r.choice(["map", "map", "reduce", "hist", "grid", "ptr", "ptr", "f2i", "f2i"])
            # Half the blocks ask for the GPU, so a kernel runs where there is
            # one whatever auto would choose; with none, the block runs on the CPU.
            dev = " :device(gpu)" if r.random() < 0.5 else ""
            src = f"pzs{k}"
            pre.append(f"u32 {src}[{n}];")
            out.append(f"    for (u32 si{k} in 0..{n}) {src}[si{k}] = si{k} * (u32){r.randint(3, 999)} + (u32){r.randint(0, 99)};")
            iv = ("i", U32)
            def body(ty):
                self.in_par = True
                garr_save = self.garrays
                self.garrays = garr_save + [(src, U32, n)]
                e = self.expr(captured + [iv], ty, 3)   # array indices are literals in range
                self.garrays = garr_save; self.in_par = False
                return e
            if shape == "map":
                ty = r.choice([U32, ("i32", 32, True), ("u16", 16, False), ("u8", 8, False)])
                pre += [f"{ty[0]} pzd{k}[{n}];", f"{ty[0]} pzq{k}[{n}];"]
                e = body(ty)
                out += [f"    par pzm{k}{dev} {{",
                        f"        for (u32 i in 0..{n}) pzd{k}[i] = ({ty[0]})({e});",
                        "    }",
                        f"    for (u32 i in 0..{n}) : serial pzq{k}[i] = ({ty[0]})({e});",
                        f"    u32 pzb{k} = (u32)0; u32 pzc{k} = (u32)0;",
                        f"    for (u32 i in 0..{n}) {{ if (pzd{k}[i] != pzq{k}[i]) pzb{k} = pzb{k} + (u32)1; pzc{k} = pzc{k} * (u32)31 + (u32)pzd{k}[i]; }}"]
            elif shape == "reduce":
                op = r.choice(["+", "*", "&", "|", "^", "min", "max"])
                ty = r.choice([U32, ("i32", 32, True), ("u64", 64, False)])
                e = body(ty)
                init = {"+": "0", "*": "1", "&": "4294967295", "|": "0", "^": "0", "min": "4294967295", "max": "0"}[op]
                if ty[0] == "i32" and op in ("&", "min"): init = "2147483647"
                upd = (f"@S@ = @S@ {op} ({ty[0]})({e});" if op not in ("min", "max")
                       else f"{{ {ty[0]} t = ({ty[0]})({e}); if (t {'<' if op == 'min' else '>'} @S@) @S@ = t; }}")
                out += [f"    {ty[0]} pzr{k} = ({ty[0]}){init};",
                        f"    {ty[0]} pzw{k} = ({ty[0]}){init};",
                        f"    par pzr{k}b{dev} :reduce({op} pzr{k}) {{",
                        f"        for (u32 i in 0..{n}) {upd.replace('@S@', f'pzr{k}')}",
                        "    }",
                        f"    for (u32 i in 0..{n}) : serial {upd.replace('@S@', f'pzw{k}')}",
                        f"    u32 pzb{k} = (pzr{k} != pzw{k}) ? (u32)1 : (u32)0; u32 pzc{k} = (u32)(pzr{k});"]
            elif shape == "hist":
                kk = r.choice([4, 16, 64, 256])
                e = body(U32)
                pre += [f"u32 pzh{k}[{kk}];", f"u32 pzg{k}[{kk}];"]
                out += [f"    for (u32 b in 0..{kk}) {{ pzh{k}[b] = b; pzg{k}[b] = b; }}",
                        f"    par pzh{k}b{dev} :reduce(+ pzh{k}[]) {{",
                        f"        for (u32 i in 0..{n}) pzh{k}[({src}[i] ^ i) & (u32){kk - 1}] += (u32)({e});",
                        "    }",
                        f"    for (u32 i in 0..{n}) : serial pzg{k}[({src}[i] ^ i) & (u32){kk - 1}] += (u32)({e});",
                        f"    u32 pzb{k} = (u32)0; u32 pzc{k} = (u32)0;",
                        f"    for (u32 b in 0..{kk}) {{ if (pzh{k}[b] != pzg{k}[b]) pzb{k} = pzb{k} + (u32)1; pzc{k} = pzc{k} * (u32)31 + pzh{k}[b]; }}"]
            elif shape == "ptr":
                # Pointers in the body (#931: par footprints too narrow, writes
                # lost under tiles): each item takes the address of its own
                # stride-3 group, writes through it, reads one write back, and
                # writes through a second pointer made from the first.
                e1 = body(U32); e2 = body(("u16", 16, False))
                pre += [f"u32 pzpg{k}[{n * 3}];", f"u32 pzpq{k}[{n * 3}];"]
                def wr(arr):
                    return (f"{{ u32* rp = &{arr}[i * (u32)3]; rp[0] = (u32)({e1}); "
                            f"rp[1] = rp[0] ^ (u32)({e2}); u32* rq = rp + 2; rq[0] = (u32)((u16)rp[1] + (u16)i); }}")
                out += [f"    par pzm{k}{dev} {{",
                        f"        for (u32 i in 0..{n}) {wr(f'pzpg{k}')}",
                        "    }",
                        f"    for (u32 i in 0..{n}) : serial {wr(f'pzpq{k}')}",
                        f"    u32 pzb{k} = (u32)0; u32 pzc{k} = (u32)0;",
                        f"    for (u32 i in 0..{n * 3}) {{ if (pzpg{k}[i] != pzpq{k}[i]) pzb{k} = pzb{k} + (u32)1; pzc{k} = pzc{k} * (u32)31 + pzpg{k}[i]; }}"]
            elif shape == "f2i":
                # Float to integer on the device: a float beyond the type's
                # range saturates to its end and a NaN gives 0, on the CPU and
                # on every GPU (owner ruling 2026-12-01). The inputs mix NaN,
                # both infinities, values far outside every integer type and
                # ordinary ones, at a scale that puts many beyond the type.
                ty = r.choice([U32, ("i32", 32, True), ("i16", 16, True), ("u16", 16, False), ("u8", 8, False), ("i8", 8, True)])
                scale = r.choice(["0.001", "1.0", "1000.0", "1.0e7", "3.0e9"])
                mul = r.choice(["1.0", "0.5", "-2.0", "65536.0"])
                pre += [f"f32 pzf{k}[{n}];", f"{ty[0]} pzd{k}[{n}];", f"{ty[0]} pzq{k}[{n}];", f"f32 pzz{k} = 0.0;"]
                out += [f"    for (u32 si in 0..{n}) : serial {{ u32 m = si % (u32)13; "
                        f"if (m == (u32)0) pzf{k}[si] = pzz{k} / pzz{k}; "
                        f"else if (m == (u32)1) pzf{k}[si] = (f32)1.0 / pzz{k}; "
                        f"else if (m == (u32)2) pzf{k}[si] = (f32)-1.0 / pzz{k}; "
                        f"else pzf{k}[si] = (f32)((i32)({src}[si] * (u32)2654435761)) * (f32){scale}; }}",
                        f"    par pzm{k}{dev} {{",
                        f"        for (u32 i in 0..{n}) pzd{k}[i] = ({ty[0]})(pzf{k}[i] * (f32){mul});",
                        "    }",
                        f"    for (u32 i in 0..{n}) : serial pzq{k}[i] = ({ty[0]})(pzf{k}[i] * (f32){mul});",
                        f"    u32 pzb{k} = (u32)0; u32 pzc{k} = (u32)0;",
                        f"    for (u32 i in 0..{n}) {{ if (pzd{k}[i] != pzq{k}[i]) pzb{k} = pzb{k} + (u32)1; pzc{k} = pzc{k} * (u32)31 + (u32)pzd{k}[i]; }}"]
            else:  # grid
                w = r.choice([8, 33, 256]); h = r.choice([4, 17, 100])
                pre += [f"u32 pzgd{k}[{w * h}];"]
                self.in_par = True
                e = self.expr(captured + [("par.x", U32), ("par.y", U32)], U32, 3)
                self.in_par = False
                es = e.replace("par.x", "gx").replace("par.y", "gy")
                out += [f"    par pzg{k}b{dev} :grid({w}, {h}) {{",
                        f"        pzgd{k}[par.y * (u32){w} + par.x] = (u32)({e});",
                        "    }",
                        f"    u32 pzb{k} = (u32)0; u32 pzc{k} = (u32)0;",
                        f"    for (u32 gy in 0..{h}) : serial for (u32 gx in 0..{w}) : serial {{ u32 want = (u32)({es}); if (pzgd{k}[gy * (u32){w} + gx] != want) pzb{k} = pzb{k} + (u32)1; pzc{k} = pzc{k} * (u32)31 + want; }}"]
            out += [f'    if (pzb{k} != (u32)0) {{ Stdio.printf("PARDIFF {k} %lu\\n", pzb{k}); }}',
                    f'    Stdio.printf("par{k} %lu\\n", pzc{k});']
        return pre, out

    # Tier 4b: tensors. Each test builds tensors from index formulas, computes
    # a tensor result (an element-wise expression with broadcasting, a view, a
    # write through a slice, a matrix product, a block-scaled round trip) and
    # checks every element against the same thing computed in scalar loops.
    # A mismatch prints TENSORDIFF, a finding even where every target agrees.
    # Integer elements, and floats holding small integers, keep it exact.
    def gen_tensor(self, scope):
        r = self.rng
        out = []
        ITY = ["i32", "u8", "i16", "u16", "u32"]
        def fill(nm, ty, dims, salt):
            idx = [f"i{d}" for d in range(len(dims))]
            loops = "".join(f"for (u32 {v} in 0..{n}) " for v, n in zip(idx, dims))
            form = " + ".join(f"{v} * (u32){r.randint(1, 13)}" for v in idx) + f" + (u32){salt}"
            return f"{loops}{nm}[{', '.join(idx)}] = ({ty})({form});"
        for _ in range(r.randint(1, 3)):
            k = self.nten; self.nten += 1
            shape = r.choice(["expr", "expr", "view", "slicew", "matmul", "mx"])
            T = f"t{k}"
            if shape in ("expr", "view", "slicew"):
                ty = r.choice(ITY); R = r.randint(1, 3)
                dims = [r.randint(1, 6) for _ in range(R)]
                out.append(f"    tensor<{ty}, {R}> {T}a = new tensor<{ty}, {R}>({', '.join(map(str, dims))});")
                out.append("    " + fill(f"{T}a", ty, dims, r.randint(0, 50)))
            idx = None
            if shape == "expr":
                # b: the same rank, each dimension the same or 1 (broadcast)
                bd = [d if r.random() < 0.6 else 1 for d in dims]
                out.append(f"    tensor<{ty}, {R}> {T}b = new tensor<{ty}, {R}>({', '.join(map(str, bd))});")
                out.append("    " + fill(f"{T}b", ty, bd, r.randint(0, 50)))
                op1 = r.choice(["+", "-", "*"]); op2 = r.choice(["+", "-", "*"])
                sc = r.randint(0, 9)
                cmp_ = r.random() < 0.25
                iv = [f"i{d}" for d in range(R)]
                bix = ", ".join(v if bd[d] != 1 else "0" for d, v in enumerate(iv))
                ai = f"{T}a[{', '.join(iv)}]"; bi = f"{T}b[{bix}]"
                if cmp_:
                    c = r.choice(["<", ">", "==", "!="])
                    out.append(f"    tensor<{ty}, {R}> {T}c = (tensor<{ty}, {R}>)({T}a {c} {T}b);")
                    want = f"({ty})({ai} {c} {bi})"
                else:
                    out.append(f"    tensor<{ty}, {R}> {T}c = ({T}a {op1} {T}b) {op2} ({ty}){sc};")
                    want = f"({ty})(({ty})({ai} {op1} {bi}) {op2} ({ty}){sc})"
                loops = "".join(f"for (u32 {v} in 0..{n}) " for v, n in zip(iv, dims))
                got = f"{T}c[{', '.join(iv)}]"
            elif shape == "view":
                iv = [f"i{d}" for d in range(R)]
                if R == 2 and r.random() < 0.5:
                    out.append(f"    tensor<{ty}, 2> {T}c = {T}a.transpose();")
                    loops = f"for (u32 i0 in 0..{dims[1]}) for (u32 i1 in 0..{dims[0]}) "
                    got = f"{T}c[i0, i1]"; want = f"{T}a[i1, i0]"
                elif R == 3 and r.random() < 0.5:
                    out.append(f"    tensor<{ty}, 3> {T}c = {T}a.permute(2, 0, 1);")
                    loops = f"for (u32 i0 in 0..{dims[2]}) for (u32 i1 in 0..{dims[0]}) for (u32 i2 in 0..{dims[1]}) "
                    got = f"{T}c[i0, i1, i2]"; want = f"{T}a[i1, i2, i0]"
                else:   # a slice that keeps every dimension, starting part way in
                    st = [r.randint(0, d - 1) for d in dims]
                    pos = ", ".join(f"{a}.." for a in st)
                    out.append(f"    tensor<{ty}, {R}> {T}c = {T}a[{pos}];")
                    loops = "".join(f"for (u32 {v} in 0..{d - a}) " for v, d, a in zip(iv, dims, st))
                    got = f"{T}c[{', '.join(iv)}]"
                    want = f"{T}a[{', '.join(f'{v} + (u32){a}' for v, a in zip(iv, st))}]"
                # a view then an expression over it
                if r.random() < 0.5:
                    sc = r.randint(1, 5)
                    out.append(f"    {T}c = {T}c * ({ty}){sc};")
                    want = f"({ty})({want} * ({ty}){sc})"
                    # the expression made a new tensor; the original is unchanged
            elif shape == "slicew":
                d0 = r.randint(0, dims[-1] - 1)
                iv = [f"i{d}" for d in range(R)]
                sl = ", ".join([".."] * (R - 1) + [str(d0)])
                val = r.randint(0, 99)
                out.append(f"    tensor<{ty}, {R}> {T}k = {T}a.copy();")
                if R == 1:
                    out.append(f"    {T}a[{d0}] = ({ty}){val};")
                else:
                    out.append(f"    {T}a[{sl}] = ({ty}){val};")
                loops = "".join(f"for (u32 {v} in 0..{n}) " for v, n in zip(iv, dims))
                last = iv[-1]
                got = f"{T}a[{', '.join(iv)}]"
                want = f"(({last} == (u32){d0}) ? ({ty}){val} : {T}k[{', '.join(iv)}])"
            elif shape == "matmul":
                fty = r.choice(["f32", "f64"])
                m, kk, n = r.randint(1, 9), r.randint(1, 12), r.randint(1, 9)
                out.append(f"    tensor<{fty}, 2> {T}a = new tensor<{fty}, 2>({m}, {kk});")
                out.append(f"    tensor<{fty}, 2> {T}b = new tensor<{fty}, 2>({kk}, {n});")
                out.append(f"    for (u32 i0 in 0..{m}) for (u32 i1 in 0..{kk}) {T}a[i0, i1] = ({fty})((i0 * (u32){r.randint(1, 7)} + i1 * (u32){r.randint(1, 7)}) % (u32)9);")
                out.append(f"    for (u32 i0 in 0..{kk}) for (u32 i1 in 0..{n}) {T}b[i0, i1] = ({fty})((i0 * (u32){r.randint(1, 7)} + i1 * (u32){r.randint(1, 7)}) % (u32)7) - ({fty})3;")
                if r.random() < 0.3:   # through a transposed copy
                    out.append(f"    tensor<{fty}, 2> {T}bt = {T}b.transpose().copy();")
                    out.append(f"    tensor<{fty}, 2> {T}c = {T}a.matmul({T}bt.transpose());")
                else:
                    out.append(f"    tensor<{fty}, 2> {T}c = {T}a.matmul({T}b);")
                out.append(f"    {fty} {T}s = ({fty})0;")
                loops = f"for (u32 i0 in 0..{m}) for (u32 i1 in 0..{n}) "
                got = f"{T}c[i0, i1]"
                want = f"{T}w"
                out.append(f"    u32 tb{k} = (u32)0; u32 tc{k} = (u32)0;")
                out.append(f"    {loops}{{ {fty} {T}w = ({fty})0; for (u32 q in 0..{kk}) {T}w = {T}w + {T}a[i0, q] * {T}b[q, i1]; "
                           f"if ({got} != {T}w) tb{k} = tb{k} + (u32)1; tc{k} = tc{k} * (u32)31 + (u32)(i32)({got}); }}")
                out += [f'    if (tb{k} != (u32)0) {{ Stdio.printf("TENSORDIFF {k} %lu\\n", tb{k}); }}',
                        f'    Stdio.printf("ten{k} %lu\\n", tc{k});']
                continue
            else:  # mx: a round trip through block-scaled storage, values it holds exactly
                fmt = r.choice(["mxfp8", "mxint8"])
                rows, cols = r.randint(1, 4), r.randint(1, 70)
                out.append(f"    tensor<f32, 2> {T}a = new tensor<f32, 2>({rows}, {cols});")
                vals = "(f32)((i0 * (u32)3 + i1 * (u32)5) % (u32)8)" if fmt == "mxfp8" else "(f32)((i0 * (u32)3 + i1 * (u32)5) % (u32)64) / (f32)64.0"
                out.append(f"    for (u32 i0 in 0..{rows}) for (u32 i1 in 0..{cols}) {T}a[i0, i1] = {vals};")
                out.append(f"    tensor<{fmt}, 2> {T}q = (tensor<{fmt}, 2>){T}a;")
                out.append(f"    tensor<f32, 2> {T}c = (tensor<f32, 2>){T}q;")
                loops = f"for (u32 i0 in 0..{rows}) for (u32 i1 in 0..{cols}) "
                got = f"{T}c[i0, i1]"; want = f"{T}a[i0, i1]"
                out.append(f"    u32 tb{k} = (u32)0; u32 tc{k} = (u32)0;")
                out.append(f"    {loops}{{ if ({got} != {want} || {T}q[i0, i1] != {want}) tb{k} = tb{k} + (u32)1; tc{k} = tc{k} * (u32)31 + (u32)({got} * (f32)64.0); }}")
                out += [f'    if (tb{k} != (u32)0) {{ Stdio.printf("TENSORDIFF {k} %lu\\n", tb{k}); }}',
                        f'    Stdio.printf("ten{k} %lu\\n", tc{k});']
                continue
            out.append(f"    u32 tb{k} = (u32)0; u32 tc{k} = (u32)0;")
            out.append(f"    {loops}{{ if ({got} != {want}) tb{k} = tb{k} + (u32)1; tc{k} = tc{k} * (u32)31 + (u32)({got}); }}")
            out += [f'    if (tb{k} != (u32)0) {{ Stdio.printf("TENSORDIFF {k} %lu\\n", tb{k}); }}',
                    f'    Stdio.printf("ten{k} %lu\\n", tc{k});']
        return out

    # Tier 5: the library's generic collections and strings, static members,
    # sizeof, multi-value returns of mixed widths, and big frames. Each part
    # checks itself where it can (a sum against its formula, a count against
    # what was added) and prints LIBDIFF on a mismatch; everything prints a
    # checksum for the cross-target comparison as well.
    def gen_lib_decls(self):
        r = self.rng; out = []
        # a class of statics: a counter and a function of it
        out += ["class SX {", "    static u32 calls;", "    static u32 bump(u32 by) { calls = calls + by; return calls; }",
                "    static void reset(u32 v) { calls = v; }", "    static u32 now(void) { return calls; }",
                f"    static u32 mix(u32 a, u32 b) {{ return (a * (u32){r.randint(3, 99)}) ^ (b + (u32){r.randint(0, 99)}); }}", "}"]
        # a three-value return of mixed widths
        t1, t2, t3 = r.choice(NARROW), r.choice(NARROW + WIDE), r.choice(NARROW)
        self.mr3 = (t1, t2, t3)
        a = ("x", t1); b = ("y", t2)
        # a free function: main's objects and local arrays are out of reach
        save = (self.in_par, self.arrays); self.in_par = True; self.arrays = []
        e1 = self.expr([a, b], t1, 2); e2 = self.expr([a, b], t2, 2); e3 = self.expr([a, b], t3, 2)
        self.in_par, self.arrays = save
        out.append(f"{t1[0]}, {t2[0]}, {t3[0]} mr3({t1[0]} x, {t2[0]} y) "
                   f"{{ return ({t1[0]})({e1}), ({t2[0]})({e2}), ({t3[0]})({e3}); }}")
        # a big frame: a local array of some kilobytes, written and summed. With
        # xt6502 in the leg, a realistic one: its software stack holds 768
        # bytes, and a frame past that is refused (#1127). The same one choice
        # either way, so a seed's program is otherwise unchanged.
        n = r.choice([8, 24, 60] if XT_SIZES else [300, 1200, 4000])
        ety = r.choice(["u32", "u16", "u8"])
        out += [f"u32 bigframe(u32 seed) {{",
                f"    {ety} big[{n}];",
                f"    for (u32 i = (u32)0; i < (u32)(sizeof(big) / sizeof(big[0])); i = i + (u32)1) big[i] = ({ety})(seed * i + (u32){r.randint(1, 9)});",
                "    u32 s = (u32)0;",
                f"    for (u32 i = (u32)0; i < (u32){n}; i = i + (u32)1) s = s * (u32)31 + (u32)big[i];",
                "    return s;", "}"]
        return out

    def gen_lib(self, scope):
        r = self.rng; out = []
        k = r.randint(0, 9999)
        # Array<T>: add, sum by get and by for-in against the formula, remove
        ety = r.choice([("i32", "(i32)"), ("u16", "(u16)"), ("u32", "(u32)")])
        n = r.randint(1, 300); m1 = r.randint(1, 9); c0 = r.randint(0, 99)
        out += [f"    Array<{ety[0]}>* la = new Array();",
                f"    for (u32 i = (u32)0; i < (u32){n}; i = i + (u32)1) la.add({ety[1]}(i * (u32){m1} + (u32){c0}));",
                "    u32 lsum = (u32)0; u32 lsum2 = (u32)0; u32 lwant = (u32)0;",
                f"    for (u32 i = (u32)0; i < (u32){n}; i = i + (u32)1) {{ lsum = lsum + (u32)la.get((u16)i); lwant = lwant + (u32)({ety[1]}(i * (u32){m1} + (u32){c0})); }}",
                f"    for ({ety[0]} e in la) lsum2 = lsum2 + (u32)e;",
                '    if (lsum != lwant || lsum2 != lwant || la.count() != (u32)' + str(n) + ') { Stdio.printf("LIBDIFF array %lu %lu %lu\\n", lsum, lsum2, lwant); }']
        if n > 2:
            out += ["    la.removeAt((u32)1);",
                    f'    if (la.count() != (u32){n - 1} || (u32)la.get((u16)1) != (u32)({ety[1]}((u32)2 * (u32){m1} + (u32){c0}))) {{ Stdio.printf("LIBDIFF removeAt\\n"); }}']
        out.append('    Stdio.printf("lib-array %lu %lu\\n", lsum, (u32)la.count());')
        # String: bytes appended one by one; length, equality, compare, hash
        ln = r.randint(0, 40); b0 = r.randint(97, 110); st = r.randint(1, 5)
        out += ['    String* ls1 = String.withCString("");',
                '    String* ls2 = String.withCString("");',
                f"    for (u32 i = (u32)0; i < (u32){ln}; i = i + (u32)1) {{ ls1.appendByte((u8)((u32){b0} + (i * (u32){st}) % (u32)26)); ls2.appendByte((u8)((u32){b0} + (i * (u32){st}) % (u32)26)); }}",
                "    ls2.appendByte((u8)122);",
                f'    if (ls1.byteLength() != (u32){ln} || ls2.byteLength() != (u32){ln + 1} || ls1.equals(ls2) || ls1.compare(ls2) >= (i8)0 || ls2.compare(ls1) <= (i8)0) {{ Stdio.printf("LIBDIFF string\\n"); }}',
                # The hash is the target's own (a u8 fold on xt6502, a u32
                # FNV-1a elsewhere): what every target must agree on is that
                # equal strings hash equal, so that is what is printed.
                "    String* ls3 = String.withCString(\"\");",
                f"    for (u32 i = (u32)0; i < (u32){ln}; i = i + (u32)1) {{ ls3.appendByte((u8)((u32){b0} + (i * (u32){st}) % (u32)26)); }}",
                '    Stdio.printf("lib-string %lu\\n", (u32)(ls1.hash() == ls3.hash()));']
        # statics
        nb = r.randint(1, 20); c0 = r.randint(0, 9)
        out += [f"    SX.reset((u32){c0});",
                f"    for (u32 i = (u32)0; i < (u32){nb}; i = i + (u32)1) SX.bump(i);",
                f'    if (SX.now() != (u32){c0 + nb * (nb - 1) // 2}) {{ Stdio.printf("LIBDIFF static %lu\\n", SX.now()); }}',
                f'    Stdio.printf("lib-static %lu %lu\\n", SX.now(), SX.mix(SX.now(), (u32){k}));']
        # the three-value return, unpacked into fresh locals
        t1, t2, t3 = self.mr3
        a = self.expr(scope, t1, 2); b = self.expr(scope, t2, 2)
        out += [f"    {t1[0]} lt1; {t2[0]} lt2; {t3[0]} lt3;",
                f"    (lt1, lt2, lt3) = mr3(({t1[0]})({a}), ({t2[0]})({b}));"]
        cols = ["(u32)lt1"] + ([f"(u32)(lt2 >> ({t2[0]})32)", "(u32)lt2"] if t2[1] == 64 else ["(u32)lt2"]) + ["(u32)lt3"]
        out.append(f'    Stdio.printf("lib-tuple {" ".join(["%lu"] * len(cols))}\\n", {", ".join(cols)});')
        out.append(f'    Stdio.printf("lib-frame %lu\\n", bigframe((u32){k}));')
        return out

    def cond(self, scope):
        """A boolean expression. `&&` / `||` are short-circuit (spec §4.4), so a
        call in the right-hand operand may or may not run — deterministic, and
        every backend must agree on which."""
        r = self.rng
        def one():
            ty = self.ty()
            return (f"({self.expr(scope, ty, 2)} {r.choice(['<','>','<=','>=','==','!='])} "
                    f"{self.expr(scope, ty, 2)})")
        k = r.random()
        if self.fvars and not self.in_par and 0.86 < k <= 0.90:
            return self.fcond(scope)
        if self.f_casts and k > 0.90:             # operands of two different widths
            t1 = self.ty(); t2 = self.ty()
            return (f"(({t1[0]})({self.expr(scope, t1, 2)}) "
                    f"{r.choice(['<','>','<=','>=','==','!='])} ({t2[0]})({self.expr(scope, t2, 2)}))")
        if k < 0.14:  return f"({one()} {r.choice(['&&','||'])} {one()})"
        if k < 0.18:  return f"(!{one()})"
        return one()

    def gen_func(self):
        # Mostly 1-3 parameters; now and then 9-12, past the eight argument
        # registers, so some arrive on the stack, packed at their own size on
        # arm64 macOS (#845: a stacked bool was read as a word).
        r = self.rng; ty = self.ty(); nm = f"fn{len(self.funcs)}"
        npar = r.randint(1, 3) if r.random() < 0.85 else r.randint(9, 12)
        params = [(f"p{i}", ty) for i in range(npar)]
        body = ""
        if self.globals and r.random() < 0.5:     # side effect: write a global
            g, gty = r.choice(self.globals)
            body = f"{g} = ({gty[0]})({self.expr(params[:], gty, 2)}); "
        e = self.expr(params[:], ty, 3)           # body may also READ globals
        self.funcs.append((nm, ty, npar))
        sig = ", ".join(f"{ty[0]} {p}" for p, _ in params)
        return f"{ty[0]} {nm}({sig}) {{ {body}return ({ty[0]})({e}); }}"

    def gen_multiret(self):
        r = self.rng; ty = self.ty(); nm = f"mr{len(self.multiret)}"; npar = r.randint(1, 3)
        params = [(f"p{i}", ty) for i in range(npar)]
        e1 = self.expr(params[:], ty, 3); e2 = self.expr(params[:], ty, 3)
        self.multiret.append((nm, ty, npar))
        sig = ", ".join(f"{ty[0]} {p}" for p, _ in params)
        return (f"{ty[0]}, {ty[0]} {nm}({sig}) "
                f"{{ return ({ty[0]})({e1}), ({ty[0]})({e2}); }}")

    def gen_classes(self, n):
        # Each class: scalar ivars, an init() ctor, a setvals() setter (one param
        # per ivar), and a mix() getter returning an expr over the ivars. Method
        # bodies reference ONLY ivars/params (+ globals + literals) — safe because
        # classes are emitted before main's locals exist, so self.expr's local
        # state (arrays/structs/ptrs/objects) is still empty here.
        r = self.rng; out = []
        for _ in range(n):
            nm = f"K{len(self.classes)}"
            ivars = [(f"iv{i}", self.ty()) for i in range(r.randint(1, 3))]
            mixTy = self.ty()
            lines = [f"class {nm} {{"]
            for iv, ty in ivars:
                lines.append(f"    {ty[0]} {iv};")
            inits = " ".join(f"{iv} = {self.lit(ty)};" for iv, ty in ivars)
            lines.append(f"    void init(void) {{ {inits} }}")
            sig = ", ".join(f"{ty[0]} a{i}" for i, (iv, ty) in enumerate(ivars))
            sets = " ".join(f"{iv} = a{i};" for i, (iv, ty) in enumerate(ivars))
            lines.append(f"    void setvals({sig}) {{ {sets} }}")
            mixe = self.expr([(iv, ty) for iv, ty in ivars], mixTy, 2)
            lines.append(f"    {mixTy[0]} mix(void) {{ return ({mixTy[0]})({mixe}); }}")
            lines.append("}")
            self.classes.append((nm, ivars, mixTy))
            out += lines
        return out

    def gen_hierarchies(self, n):
        # A base class with ivars + a virtual vget(), and 1-2 derived classes
        # that OVERRIDE vget() (different expr) — so calling vget() through a
        # base* reference must dynamically dispatch to the concrete override.
        # setb() (base-only, not overridden) sets the inherited ivars to runtime
        # values, so vget()'s result depends on them (not just init literals).
        r = self.rng; out = []
        for _ in range(n):
            base = f"B{len(self.hierarchies)}"
            bivars = [(f"b{i}", self.ty()) for i in range(r.randint(1, 2))]
            vgetTy = self.ty()
            ivscope = [(iv, ty) for iv, ty in bivars]
            def vget(retTy):
                return (f"    {retTy[0]} vget(void) {{ return ({retTy[0]})"
                        f"({self.expr(ivscope, retTy, 2)}); }}")
            lines = [f"class {base} {{"]
            for iv, ty in bivars:
                lines.append(f"    {ty[0]} {iv};")
            inits = " ".join(f"{iv} = {self.lit(ty)};" for iv, ty in bivars)
            lines.append(f"    void init(void) {{ {inits} }}")
            sig = ", ".join(f"{ty[0]} a{i}" for i, (iv, ty) in enumerate(bivars))
            sets = " ".join(f"{iv} = a{i};" for i, (iv, ty) in enumerate(bivars))
            lines.append(f"    void setb({sig}) {{ {sets} }}")
            lines.append(vget(vgetTy))
            lines.append("}")
            derived = []
            for di in range(r.randint(1, 2)):
                D = f"D{len(self.hierarchies)}_{di}"
                lines.append(f"class {D} : {base} {{")
                lines.append(f"    void init(void) {{ {inits} }}")
                lines.append(vget(vgetTy))         # OVERRIDE — independent expr
                lines.append("}")
                derived.append(D)
            self.hierarchies.append((base, bivars, vgetTy, derived))
            out += lines
        return out

    def gen_tracked_classes(self, n):
        # Classes whose dealloc() bumps a dedicated global counter. Some hold a
        # STRONG ivar of a lower-indexed tracked class, so releasing the parent
        # cascades into the child (another dealloc). churn() exercises ARC; the
        # counters are the oracle — a backend that over-/under-releases diverges.
        r = self.rng; out = []
        for _ in range(n):
            i = len(self.tracked); nm = f"TC{i}"; ctr = f"dc{i}"
            child = r.choice(self.tracked)[0] if self.tracked and r.random() < 0.6 else None
            out.append(f"u16 {ctr};")
            lines = [f"class {nm} {{", "    u16 v;"]
            if child: lines.append(f"    {child}* kid;")
            lv_in = " live = live + (u16)1;" if self.f_exc else ""
            lv_out = " live = live - (u16)1;" if self.f_exc else ""
            lines.append(f"    void init(void) {{ v = (u16)0;{lv_in} }}")
            lines.append(f"    void dealloc(void) {{ {ctr} = {ctr} + (u16)1;{lv_out} }}")
            lines.append("}")
            self.tracked.append((nm, child)); self.dcounters.append(ctr)
            out += lines
        return out

    def gen_protocols(self, n):
        # A protocol + 2-3 conforming classes with INDEPENDENT method bodies, so
        # a call through a protocol-typed pointer must land in the right class's
        # vtable slot. One method per protocol is `optional` and implemented by
        # only some conformers — the `^`-is-null test (spec 8.5) is the oracle
        # for a slot that should be empty.
        r = self.rng; out = []
        for _ in range(n):
            pn = f"PR{len(self.protos)}"
            methods = [(f"pm{i}", self.ty(), False) for i in range(r.randint(1, 2))]
            methods.append((f"pmx{len(self.protos)}", r.choice(NARROW), True))  # optional
            out.append(f"protocol {pn} {{")
            for m, rty, opt in methods:
                out.append(f"    {'optional ' if opt else ''}{rty[0]} {m}(void);")
            out.append("}")
            for m, rty, opt in methods:
                if opt: out.append(f"typedef {rty[0]} {pn}_{m}_t(void);")
            self.protos.append((pn, methods))
            for ci in range(r.randint(2, 3)):
                cn = f"{pn}C{ci}"
                ivars = [(f"pv{i}", self.ty()) for i in range(r.randint(1, 2))]
                out.append(f"class {cn} <{pn}> {{")
                for iv, ty in ivars: out.append(f"    {ty[0]} {iv};")
                out.append("    void init(void) { " +
                           " ".join(f"{iv} = {self.lit(ty)};" for iv, ty in ivars) + " }")
                sig = ", ".join(f"{ty[0]} a{i}" for i, (iv, ty) in enumerate(ivars))
                sets = " ".join(f"{iv} = a{i};" for i, (iv, ty) in enumerate(ivars))
                out.append(f"    void setp({sig}) {{ {sets} }}")
                for m, rty, opt in methods:
                    if opt and ci % 2 == 1: continue          # left unimplemented
                    body = self.expr(list(ivars), rty, 2)
                    out.append(f"    {rty[0]} {m}(void) {{ return ({rty[0]})({body}); }}")
                out.append("}")
                self.proto_impls.append((cn, pn, methods, ivars))
        return out

    def gen_chains(self, n):
        # A 3-4 deep single-inheritance chain. Every level overrides who() and
        # each override reads the ivars introduced ABOVE it, so a wrong vtable
        # slot or a wrong object layout both show up in the printed value.
        r = self.rng; out = []
        for _ in range(n):
            depth = r.randint(3, 4); names = []; ivars = []
            whoTy = r.choice(NARROW)
            for lv in range(depth):
                cn = f"H{len(self.chains)}_{lv}"
                mine = [(f"h{len(self.chains)}_{lv}", self.ty())]
                visible = ivars + mine
                out.append(f"class {cn}{'' if lv == 0 else ' : ' + names[-1]} {{")
                for iv, ty in mine: out.append(f"    {ty[0]} {iv};")
                sup = "" if lv == 0 else "super.init(); "
                out.append(f"    void init(void) {{ {sup}" +
                           " ".join(f"{iv} = {self.lit(ty)};" for iv, ty in mine) + " }")
                if lv == 0:
                    sig = ", ".join(f"{ty[0]} a{i}" for i, (iv, ty) in enumerate(mine))
                    sets = " ".join(f"{iv} = a{i};" for i, (iv, ty) in enumerate(mine))
                    out.append(f"    void seth({sig}) {{ {sets} }}")
                out.append(f"    {whoTy[0]} who(void) {{ return ({whoTy[0]})"
                           f"({self.expr(list(visible), whoTy, 2)}); }}")
                out.append("}")
                names.append(cn); ivars = visible
            self.chains.append((names, [ivars[0]], whoTy))
        return out

    def gen_weak_classes(self, n):
        # An observer holding a weak: back-pointer at a tracked class. When the
        # target is released the slot must read back as null — the counted
        # before/after pair is the oracle (and the reason weak needs a helper
        # function: main's own objects outlive main's printf).
        r = self.rng; out = []
        for _ in range(n):
            if not self.tracked: break
            tgt = r.choice(self.tracked)[0]
            on = f"W{len(self.weakers)}"
            out += [f"class {on} {{",
                    f"    weak:{tgt}* tw;",
                    "    u16 k;",
                    "    void init(void) { k = (u16)0; }",
                    "}"]
            out.append(f"weak:{tgt}* gw{len(self.weakers)};")
            self.weakers.append((on, tgt))
        return out

    def gen_weak_probe(self):
        # Observe the weak slots from inside a helper: the target dies at the
        # helper's scope exit, so main can print "was it non-null, is it null
        # now" — two facts every backend must agree on.
        lines = ["u16 weakprobe(void) {", "    u16 seen = (u16)0;"]
        for i, (on, tgt) in enumerate(self.weakers):
            lines += [f"    {tgt}* wt{i} = new {tgt}();",
                      f"    {on}* wo{i} = new {on}();",
                      f"    wo{i}.tw = wt{i};",
                      f"    gw{i} = wt{i};",
                      f"    if (wo{i}.tw != 0) {{ seen = seen + (u16)1; }}",
                      f"    if (gw{i} != 0) {{ seen = seen + (u16)2; }}"]
        lines += ["    return seen;", "}"]
        return lines

    def gen_objfns(self, n):
        # Functions that take an object by reference and functions that RETURN a
        # freshly-made one (returns-retained: the caller adopts it, and ARC must
        # not double-release).
        r = self.rng; out = []
        for _ in range(n):
            if not self.classes: break
            cn, ivars, mixTy = r.choice(self.classes)
            fn = f"of{len(self.objfns)}"
            rty = r.choice([t for _, t in ivars] + [mixTy])
            body = self.expr([(f"o.{iv}", ty) for iv, ty in ivars], rty, 2)
            out.append(f"{rty[0]} {fn}({cn}* o) {{ return ({rty[0]})({body}); }}")
            self.objfns.append((fn, cn, rty))
            mk = f"om{len(self.objmakers)}"
            args = ", ".join(f"{ty[0]} a{i}" for i, (iv, ty) in enumerate(ivars))
            sets = ", ".join(f"a{i}" for i in range(len(ivars)))
            out.append(f"{cn}* {mk}({args}) {{ {cn}* o = new {cn}(); "
                       f"o.setvals({sets}); return o; }}")
            self.objmakers.append((mk, cn, ivars, mixTy))
        return out

    def gen_global_arrays(self, n):
        # Module-level arrays: absolutely addressed (not frame-relative), which
        # is what the vectoriser-shaped loops need — a 32-element local array
        # would exceed the xt6502 frame budget on its own.
        r = self.rng; out = []
        for _ in range(n):
            ty = r.choice(VEC_TYPES); K = r.choice([8, 12, 16, 24, 32])
            nm = f"ga{len(self.garrays)}"
            out.append(f"{ty[0]} {nm}[{K}];")
            self.garrays.append((nm, ty, K))
        return out

    def gen_class_global_array(self):
        # A GLOBAL array of class pointers: ARC has to manage the elements, and
        # reassigning one must release the old occupant exactly once (#1150).
        if not self.tracked: return []
        tc = self.rng.choice(self.tracked)[0]
        return [f"{tc}* gca[3];",
                "u16 gcafill(void) {",
                "    for (i16 i = (i16)0; i < (i16)3; i = i + (i16)1) {",
                f"        gca[i] = new {tc}();",
                "        gca[i].v = (u16)(i + (i16)1);",
                "    }",
                f"    gca[1] = new {tc}();",     # reassign: releases the old element
                "    u16 s = gca[0].v + gca[1].v + gca[2].v;",
                "    for (i16 i = (i16)0; i < (i16)3; i = i + (i16)1) { gca[i] = 0; }",
                "    return s;",
                "}"]

    # Tier 2: errors. Every error class and tracked class counts itself in
    # `live`, so a throw that leaks an object (or releases one twice) shows up
    # as a LEAK line, which is a finding even when every variant agrees.
    def gen_errors(self):
        r = self.rng; U16 = ("u16", 16, False)
        out = ["u16 gdef;"]
        msg = "    String* message(void) { return (String*)0; }"
        out += ["class EK0 <Error> {", "    u16 code;", msg,
                "    void init(u16 c) { code = c; live = live + (u16)1; }",
                "    void dealloc(void) { live = live - (u16)1; }", "}"]
        self.errclasses.append(("EK0", None))
        if r.random() < 0.6:                          # a subclass: typed arms in order
            out += ["class EK1 : EK0 {", "    u16 extra;",
                    "    void init(u16 c) { super.init(c); extra = c ^ (u16)$5a; }", "}"]
            self.errclasses.append(("EK1", "EK0"))
        else:
            out += ["class EK1 <Error> {", "    u16 code;", msg,
                    "    void init(u16 c) { code = c; live = live + (u16)1; }",
                    "    void dealloc(void) { live = live - (u16)1; }", "}"]
            self.errclasses.append(("EK1", None))
        for i in range(r.randint(1, 3)):
            nm = f"tf{i}"; sc = [("a", U16), ("b", U16)]
            body = [f"u16 {nm}(u16 a, u16 b) throws {{"]
            if self.tracked and r.random() < 0.7:     # an object alive across the throw
                tc, child = r.choice(self.tracked)
                body.append(f"    {tc}* hold = new {tc}();")
                if child and r.random() < 0.5:
                    body.append(f"    hold.kid = new {child}();")
            if r.random() < 0.5:
                body.append("    defer { gdef = gdef + (u16)1; }")
            body.append("    u16 c = (u16)0;")
            if self.throwers and r.random() < 0.7:
                callee = r.choice(self.throwers)[0]
                args = f"(u16)({self.expr(sc, U16, 2)}), (u16)({self.expr(sc, U16, 2)})"
                if r.random() < 0.5:                  # propagate without a try
                    body.append(f"    c = {callee}({args});")
                else:                                 # catch, maybe rethrow
                    ek = r.choice(self.errclasses)[0]
                    body += [f"    try {{ c = {callee}({args}); }}",
                             f"    catch ({ek} e) {{",
                             f"        if (({self.cond([('a', U16), ('b', U16)])})) throw e;",
                             "        c = e.code;", "    }"]
                    if r.random() < 0.5:
                        body.append("    catch (e) { c = (u16)7; }")
            ek = r.choice(self.errclasses)[0]
            # a random condition is usually lopsided; a parity test on the
            # arguments throws on about half the calls
            tc = (self.cond(sc) if r.random() < 0.35
                  else f"(((a ^ b) & (u16){r.choice([1, 2, 4])}) == (u16)0)")
            if r.random() < 0.3 and self.tracked:     # the throw from inside a loop
                tc2 = r.choice(self.tracked)[0]
                body += [f"    for (u16 i = (u16)0; i < (u16)3; i = i + (u16)1) {{",
                         f"        {tc2}* it = new {tc2}();",
                         f"        if (i == (b & (u16)3)) {{ if ({tc}) throw new {ek}(i); }}",
                         "    }"]
            else:
                body.append(f"    if ({tc}) throw new {ek}((u16)({self.expr(sc, U16, 2)}));")
            body.append(f"    return (u16)(c + ({self.expr(sc, U16, 2)}));")
            body.append("}")
            out += body
            self.throwers.append((nm, 2))
        return out

    def st_try(self, scope, ind, depth):
        r = self.rng
        v, ty = r.choice(scope)
        lk = f"lk{self.n}"; self.n += 1
        lines = [f"{ind}{{", f"{ind}    u16 {lk} = live;", f"{ind}    try {{"]
        for _ in range(r.randint(1, 2)):
            f = r.choice(self.throwers)[0]
            a = self.expr(scope, ("u16", 16, False), 2); b = self.expr(scope, ("u16", 16, False), 2)
            lines.append(f"{ind}        {v} = ({ty[0]})({v} + ({ty[0]}){f}((u16)({a}), (u16)({b})));")
        lines.append(f"{ind}    }}")
        arms = [e for e in self.errclasses]
        # a subclass arm must come before its base's, or it can never run
        arms.sort(key=lambda e: 0 if e[1] else 1)
        for nm, _ in arms:
            if r.random() < 0.7:
                lines.append(f"{ind}    catch ({nm} e) {{ {v} = ({ty[0]})({v} ^ ({ty[0]})e.code); }}")
        lines.append(f"{ind}    catch (e) {{ {v} = ({ty[0]})({v} + ({ty[0]})1); }}")
        lines.append(f'{ind}    if (live != {lk}) {{ Stdio.printf("LEAK %lu %lu\\n", (u32){lk}, (u32)live); }}')
        lines.append(f"{ind}}}")
        return lines

    def gen_churn(self):
        # Create K tracked objects, optionally set/reassign their strong ivar,
        # return — ARC releases everything at function exit (cascading through
        # strong ivars), bumping the counters a deterministic number of times.
        r = self.rng; lines = ["u16 churn(void) {"]; k = 0
        for _ in range(r.randint(1, 3)):
            tc, child = r.choice(self.tracked); nm = f"tk{k}"; k += 1
            lines.append(f"    {tc}* {nm} = new {tc}();")
            if child:
                lines.append(f"    {nm}.kid = new {child}();")        # strong ivar → cascade
                if r.random() < 0.5:
                    lines.append(f"    {nm}.kid = new {child}();")    # reassign → release old
        lines.append("    return (u16)0;")
        lines.append("}")
        return lines

    # ── statement kinds added after the v12 generator ──────────────────────
    # Kept in one dispatcher rather than extended onto block()'s threshold
    # chain, so a new construct does not silently re-weight every old one.
    def new_stmt(self, scope, ind, depth):
        r = self.rng
        kinds = []
        if scope:                       kinds += ["compound", "incdec", "compound"]
        if self.useVec and self.garrays: kinds += ["vec"] * 4
        if self.useForIn and (self.arrays or self.garrays): kinds += ["forin_arr", "forin_slice"]
        if self.useForIn and scope:     kinds += ["forin_range"]
        if scope:                       kinds += ["loopctl", "unrollfor"]
        if self.useProto and self.proto_impls: kinds += ["protoref"] * 2
        if self.useDeep and self.chains:       kinds += ["chainref"] * 2
        if self.useBound and self.objects:     kinds += ["bound"] * 2
        if self.useObjFn and self.objmakers:   kinds += ["objmake"] * 2
        if self.throwers and scope:            kinds += ["try"] * 3
        if self.fvars:                         kinds += ["fassign"] * 4
        if self.useNest and scope:             kinds += ["loopnest"] * 6
        if self.useNest and scope and self.nestfns: kinds += ["nestcall"] * 2
        if not kinds: return []
        return getattr(self, "st_" + r.choice(kinds))(scope, ind, depth)

    def st_compound(self, scope, ind, depth):
        r = self.rng; v, ty = r.choice(scope)
        op = r.choice(["+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "<<=", ">>="])
        e = self.expr(scope, ty, 2)
        if op in ("/=", "%="):                                     # divisor != 0, mostly
            if r.random() < 1.0 / 16: self.divzero = True
            else: e = f"({e} | ({ty[0]})1)"
        if op in ("<<=", ">>="): e = f"({e} & ({ty[0]}){ty[1]-1})"  # distance in range
        return [f"{ind}{v} {op} ({ty[0]})({e});"]

    def st_incdec(self, scope, ind, depth):
        r = self.rng; v, ty = r.choice(scope)
        return [f"{ind}" + r.choice([f"{v}++;", f"{v}--;", f"++{v};", f"--{v};"])]

    def st_loopctl(self, scope, ind, depth):
        # break / continue out of a counted loop — the trip count becomes a
        # property of the body, not of the header, which is what an optimiser
        # that rewrites the header has to preserve.
        r = self.rng; v, vty = r.choice(scope); K = r.randint(3, 8)
        i = f"lc{self.n}"; self.n += 1
        inner = scope + [(i, ("i16", 16, True))]
        out = [f"{ind}for (i16 {i} = (i16)0; {i} < (i16){K}; {i} = {i} + (i16)1) {{"]
        if r.random() < 0.5:
            out.append(f"{ind}    if ({i} == (i16){r.randint(1, K-1)}) {{ continue; }}")
        out.append(f"{ind}    if ({self.cond(inner)}) {{ break; }}")
        out.append(f"{ind}    {v} = ({vty[0]})({self.expr(inner, vty, 2)});")
        out.append(f"{ind}}}")
        return out

    def nest_loops(self, scope, ind, ctrs, body, early=None):
        """Loops over ctrs, outermost first, around body(inner, ind). Each
        level may test its bound against the level outside it (a triangular
        nest), count down to zero, and leave early: a break or continue before
        or after the level inside it, or a bare break that ends the level on
        its first trip. `early(inner, ind)`, when given, returns lines that may
        leave the whole function. Every counter is declared OUTSIDE the nest,
        so its final value is still in scope (and printed) afterwards: that is
        what an optimiser that moves or splits a loop has to get right."""
        r = self.rng; I16 = "i16"
        def level(k, ind):
            c = ctrs[k]; inner = scope + [(x, ("i16", 16, True)) for x in ctrs[:k + 1]]
            if k > 0 and r.random() < 0.3:
                hi = f"{ctrs[k - 1]} + ({I16}){r.randint(0, 2)}"
            else:
                hi = f"({I16}){r.randint(0, 7)}"
            if r.random() < 0.3:
                head = f"for ({c} = {hi}; {c} >= ({I16})0; {c} = {c} - ({I16})1)"
            else:
                head = f"for ({c} = ({I16})0; {c} < {hi}; {c} = {c} + ({I16})1)"
            out = [f"{ind}{head} {{"]
            sub = ind + "    "
            def leave():
                # On the counter, on anything in scope, or on what is outside
                # the nest alone: a test the loops cannot change, which leaves
                # an inner loop invariant in the loops around it (#1719).
                x = r.random()
                if x < 0.3:  return [f"{sub}if ({c} == ({I16}){r.randint(0, 4)}) {{ {r.choice(['break', 'continue'])}; }}"]
                if x < 0.55: return [f"{sub}if ({self.cond(inner)}) {{ {r.choice(['break', 'break', 'continue'])}; }}"]
                if x < 0.85 and scope: return [f"{sub}if ({self.cond(scope)}) {{ {r.choice(['break', 'break', 'continue'])}; }}"]
                return []
            if r.random() < 0.5: out += leave()
            if early and r.random() < 0.35: out += early(inner, sub)
            if k + 1 < len(ctrs):
                if r.random() < 0.3: out += body(inner, sub)
                out += level(k + 1, sub)
                if r.random() < 0.5: out += body(inner, sub)
            else:
                out += body(inner, sub)
            if r.random() < 0.5: out += leave()
            if r.random() < 0.12: out.append(f"{sub}break;")
            out.append(f"{ind}}}")
            return out
        return level(0, ind)

    def st_loopnest(self, scope, ind, depth):
        # A 2-4 deep nest updating one or two variables from outside it.
        r = self.rng
        accs = r.sample(scope, min(len(scope), r.randint(1, 2)))
        ctrs = []; out = []
        for _ in range(r.randint(2, 4)):
            c = f"nc{self.n}"; self.n += 1; ctrs.append(c)
            out.append(f"{ind}i16 {c} = (i16)0;")
        bare = r.random() < 0.4     # loops that only count and leave (#1713, #1719)
        def body(inner, sub):
            if bare and r.random() < 0.7: return []
            v, vty = r.choice(accs)
            if r.random() < 0.5:
                return [f"{sub}{v} = ({vty[0]})({v} + ({vty[0]})({self.expr(inner, vty, 1)}));"]
            return [f"{sub}{v} = ({vty[0]})({self.expr(inner, vty, 2)});"]
        out += self.nest_loops(scope, ind, ctrs, body)
        for c in ctrs: scope.append((c, ("i16", 16, True)))
        return out

    def gen_nestfn(self):
        # An i32 function whose nest can return from any level, with the
        # counters folded into what it returns either way.
        r = self.rng; nm = f"nf{len(self.nestfns)}"; npar = r.randint(1, 2)
        I32 = ("i32", 32, True)
        params = [(f"p{i}", ("i16", 16, True)) for i in range(npar)]
        scope = params[:] + [("s", I32)]
        ctrs = [f"c{i}" for i in range(r.randint(2, 3))]
        lines = [f"i32 {nm}({', '.join(f'i16 {p}' for p, _ in params)})", "{",
                 "    i32 s = (i32)p0;"]
        lines += [f"    i16 {c} = (i16)0;" for c in ctrs]
        def body(inner, sub):
            return [f"{sub}s = s + (i32)({self.expr(inner, ('i16', 16, True), 1)});"]
        def early(inner, sub):
            return [f"{sub}if ({self.cond(inner)}) {{ return s + (i32){r.choice(ctrs)}; }}"]
        lines += self.nest_loops(scope, "    ", ctrs, body, early)
        lines.append("    return s + " + " + ".join(f"(i32){c} * (i32){r.randint(1, 9)}" for c in ctrs) + ";")
        lines.append("}")
        self.nestfns.append((nm, npar))
        return "\n".join(lines)

    def st_nestcall(self, scope, ind, depth):
        r = self.rng; nm, npar = r.choice(self.nestfns)
        args = ", ".join(f"(i16)({self.expr(scope, ('i16', 16, True), 1)})" for _ in range(npar))
        v = self.fresh(scope, ("i32", 32, True))
        return [f"{ind}i32 {v} = {nm}({args});"]

    def st_unrollfor(self, scope, ind, depth):
        r = self.rng; v, vty = r.choice(scope); K = r.randint(2, 6)
        i = f"lc{self.n}"; self.n += 1
        inner = scope + [(i, ("i16", 16, True))]
        return [f"{ind}for (i16 {i} = (i16)0; {i} < (i16){K}; {i} = {i} + (i16)1) :unroll "
                f"{{ {v} = ({vty[0]})({self.expr(inner, vty, 2)}); }}"]

    def st_forin_arr(self, scope, ind, depth):
        r = self.rng
        pool = [a for a in self.arrays] + [g for g in self.garrays]
        nm, ety, size = r.choice(pool)
        acc = self.fresh(scope, ety)
        # ev, not fv: the float variables are fv<k>, and a loop variable of
        # the same name shadowed one, so a float expression divided the
        # integer element by itself unguarded (0 / 0 traps on m68k).
        v = f"ev{self.n}"; self.n += 1
        inner = scope + [(v, ety)]
        return [f"{ind}{ety[0]} {acc} = ({ety[0]})0;",
                f"{ind}for ({ety[0]} {v} in {nm}) {{ {acc} = ({ety[0]})"
                f"({self.expr(inner, ety, 1)}); }}"]

    def st_forin_slice(self, scope, ind, depth):
        r = self.rng
        pool = [a for a in self.arrays] + [g for g in self.garrays]
        nm, ety, size = r.choice(pool)
        lo = r.randint(0, size - 2); hi = r.randint(lo + 1, size)
        sl = r.choice([f"{lo}..{hi}", f"{lo}...{min(hi, size-1)}", f"..{hi}", f"{lo}.."])
        acc = self.fresh(scope, ety)
        # ev, not fv: the float variables are fv<k>, and a loop variable of
        # the same name shadowed one, so a float expression divided the
        # integer element by itself unguarded (0 / 0 traps on m68k).
        v = f"ev{self.n}"; self.n += 1
        inner = scope + [(v, ety)]
        return [f"{ind}{ety[0]} {acc} = ({ety[0]})0;",
                f"{ind}for ({ety[0]} {v} in {nm}[{sl}]) {{ {acc} = ({ety[0]})"
                f"({self.expr(inner, ety, 1)}); }}"]

    def st_forin_range(self, scope, ind, depth):
        r = self.rng; v, vty = r.choice(scope)
        lo = r.randint(0, 5); hi = lo + r.randint(1, 12)
        step = r.choice(["", "", f" step {r.randint(2, 3)}"])
        dots = r.choice(["..", "..."])
        i = f"lc{self.n}"; self.n += 1
        inner = scope + [(i, ("i16", 16, True))]
        return [f"{ind}for (i16 {i} in {lo}{dots}{hi}{step}) {{ {v} = ({vty[0]})"
                f"({self.expr(inner, vty, 2)}); }}"]

    def st_vec(self, scope, ind, depth):
        """A loop shaped like the ones the auto-vectoriser recognises: map,
        reduction, widening sum, dot product, count and max. Deliberately
        parameterised on the two things that broke recognisers recently — a
        NON-ZERO start (#1125/#1126) and a RUNTIME trip count (#1133/#1138)."""
        r = self.rng
        src, ety, size = r.choice(self.garrays)
        i = f"lc{self.n}"; self.n += 1
        start = r.choice([0, 0, 0, 1, 2, 3])
        step  = r.choice([1, 1, 1, 2])
        out = []
        if r.random() < 0.5:                       # runtime trip count
            n = f"nt{self.n}"; self.n += 1
            e = self.expr(scope, ("u16", 16, False), 1)
            out.append(f"{ind}i16 {n} = (i16)((({e}) % (u16){size}) + (u16)1);")
            scope.append((n, ("i16", 16, True)))
        else:
            n = f"(i16){r.randint(max(start+1, 2), size)}"
        inner = scope + [(i, ("i16", 16, True))]
        head = (f"{ind}for (i16 {i} = (i16){start}; {i} < {n}; "
                f"{i} = {i} + (i16){step})")
        shape = r.choice(["map", "reduce", "widen", "dot", "count", "max"])
        same = [a for a in self.garrays if a[1] == ety and a[2] == size]
        if shape == "map":
            dst = r.choice(same)[0]
            k = self.lit(ety); c = self.lit(ety)
            out.append(f"{head} {{ {dst}[{i}] = ({ety[0]})({src}[{i}] * ({ety[0]}){k} "
                       f"+ ({ety[0]}){c}); }}")
        elif shape == "reduce":
            acc = self.fresh(scope, ety)
            out.append(f"{ind}{ety[0]} {acc} = ({ety[0]}){self.lit(ety)};")
            out.append(f"{head} {{ {acc} = ({ety[0]})({acc} + {src}[{i}]); }}")
        elif shape == "widen":
            wt = r.choice([("u32",32,False), ("i32",32,True)])
            acc = self.fresh(scope, wt)
            out.append(f"{ind}{wt[0]} {acc} = ({wt[0]})0;")
            out.append(f"{head} {{ {acc} = ({wt[0]})({acc} + ({wt[0]}){src}[{i}]); }}")
        elif shape == "dot" and len(same) > 1:
            b = r.choice([a for a in same if a[0] != src])[0]
            acc = self.fresh(scope, ety)
            out.append(f"{ind}{ety[0]} {acc} = ({ety[0]})0;")
            out.append(f"{head} {{ {acc} = ({ety[0]})({acc} + ({ety[0]})"
                       f"({src}[{i}] * {b}[{i}])); }}")
        elif shape == "count":
            cnt = self.fresh(scope, ("u16", 16, False))
            out.append(f"{ind}u16 {cnt} = (u16)0;")
            out.append(f"{head} {{ if ({src}[{i}] > ({ety[0]}){self.lit(ety)}) "
                       f"{{ {cnt} = {cnt} + (u16)1; }} }}")
        else:                                                       # running max
            best = self.fresh(scope, ety)
            out.append(f"{ind}{ety[0]} {best} = {src}[{start}];")
            out.append(f"{head} {{ if ({src}[{i}] > {best}) {{ {best} = {src}[{i}]; }} }}")
        return out

    def st_protoref(self, scope, ind, depth):
        # A protocol-typed pointer to a conforming instance: the call must land
        # in the class's own slot, and the OPTIONAL method's `^` must be null on
        # exactly the classes that left it out.
        r = self.rng
        cn, pn, methods, ivars = r.choice(self.proto_impls)
        obj = f"pi{self.n}"; self.n += 1
        pv  = f"pp{self.n}"; self.n += 1
        out = [f"{ind}{cn}* {obj} = new {cn}();"]
        args = ", ".join(f"({ty[0]})({self.expr(scope, ty, 2)})" for iv, ty in ivars)
        out.append(f"{ind}{obj}.setp({args});")
        out.append(f"{ind}{pn}* {pv} = {obj};")
        self.proto_refs.append((pv, pn, methods))
        opt = [m for m in methods if m[2]]
        if opt:
            m, rty, _ = opt[0]
            h = f"ph{self.n}"; self.n += 1
            acc = self.fresh(scope, rty)
            out.append(f"{ind}{pn}_{m}_t^ {h} = &{pv}.{m};")
            out.append(f"{ind}{rty[0]} {acc} = ({rty[0]})0;")
            out.append(f"{ind}if ({h}) {{ {acc} = {h}(); }}")
        return out

    def st_chainref(self, scope, ind, depth):
        r = self.rng
        names, ivars, whoTy = r.choice(self.chains)
        root = names[0]; conc = r.choice(names)
        nm = f"ch{self.n}"; self.n += 1
        out = [f"{ind}{root}* {nm} = new {conc}();"]
        args = ", ".join(f"({ty[0]})({self.expr(scope, ty, 2)})" for iv, ty in ivars)
        out.append(f"{ind}{nm}.seth({args});")
        self.chain_refs.append((nm, root, ivars, whoTy))
        return out

    def st_bound(self, scope, ind, depth):
        # `&obj.method` — a two-word value that auto-zeroes when its receiver
        # dies. Taken over a live object here, so it must stay callable.
        r = self.rng
        o = r.choice(self.objects)
        nm = f"bm{self.n}"; self.n += 1
        td = f"bmt{self.n}"; self.n += 1
        self.typedefs.append(f"typedef {o[3][0]} {td}(void);")
        acc = self.fresh(scope, o[3])
        self.bmethods.append((nm, td, o[3], 0))
        return [f"{ind}{td}^ {nm} = &{o[0]}.mix;",
                f"{ind}{o[3][0]} {acc} = ({o[3][0]})0;",
                f"{ind}if ({nm}) {{ {acc} = {nm}(); }}"]

    def st_objmake(self, scope, ind, depth):
        # A function that RETURNS a new object: the caller adopts it (returns-
        # retained), so ARC must release it exactly once at scope exit.
        r = self.rng
        mk, cn, ivars, mixTy = r.choice(self.objmakers)
        nm = f"oi{self.n}"; self.n += 1     # not om{n}: the makers are named om0..
        args = ", ".join(f"({ty[0]})({self.expr(scope, ty, 2)})" for iv, ty in ivars)
        self.objects.append((nm, cn, ivars, mixTy))
        return [f"{ind}{cn}* {nm} = {mk}({args});"]

    def block(self, scope, indent, depth, nstmts):
        r = self.rng; ind = "    " * indent; lines = []
        for _ in range(nstmts):
            if r.random() < 0.35:
                fresh = self.new_stmt(scope, ind, depth)
                if fresh:
                    lines += fresh; continue
            k = r.random()
            if k < 0.45 or len(scope) < 2 or depth <= 0:                # scalar declaration
                ty = self.ty(); e = self.expr(scope, ty, r.randint(0, 4))
                nm = self.fresh(scope, ty)
                lines.append(f"{ind}{ty[0]} {nm} = ({ty[0]})({e});")
            elif k < 0.50 and self.globals:                             # write a global
                g, gty = r.choice(self.globals)
                lines.append(f"{ind}{g} = ({gty[0]})({self.expr(scope, gty, 3)});")
            elif k < 0.58:                                              # local array (+ init all)
                ty = r.choice(VEC_TYPES); K = r.randint(2, 5); nm = f"ar{self.n}"; self.n += 1
                lines.append(f"{ind}{ty[0]} {nm}[{K}];")
                for j in range(K):
                    lines.append(f"{ind}{nm}[{j}] = ({ty[0]})({self.expr(scope, ty, 2)});")
                self.arrays.append((nm, ty, K))
            elif k < 0.68 and self.struct_types and r.random() < 0.3:   # array of structs
                tn, fields = r.choice(self.struct_types); K = r.randint(2, 3)
                nm = f"sa{self.n}"; self.n += 1
                lines.append(f"{ind}{tn} {nm}[{K}];")
                for j in range(K):
                    for path, fty in self.struct_leaves(f"{nm}[{j}]", fields):
                        lines.append(f"{ind}{path} = ({fty[0]})({self.expr(scope, fty, 2)});")
                self.struct_arrays.append((nm, tn, K, fields))
            elif k < 0.68 and self.struct_types:                       # struct var
                tn, fields = r.choice(self.struct_types); nm = f"st{self.n}"; self.n += 1
                if tn in self.struct_makers and r.random() < 0.5:   # via maker (sret)
                    args = ", ".join(self.expr(scope, fty, 2) for fn, fty in fields)
                    lines.append(f"{ind}{tn} {nm} = {self.struct_makers[tn]}({args});")
                else:                       # field-by-field (handles nested)
                    lines.append(f"{ind}{tn} {nm};")
                    for path, fty in self.struct_leaves(nm, fields):
                        lines.append(f"{ind}{path} = ({fty[0]})({self.expr(scope, fty, 2)});")
                self.struct_vars.append((nm, tn, fields))
            elif k < 0.76 and self.arrays and r.random() < 0.6:        # pointer INTO an array
                arr, ety, size = r.choice(self.arrays); base = r.randint(0, size - 1)
                nm = f"ap{self.n}"; self.n += 1
                lines.append(f"{ind}{ety[0]}* {nm} = &{arr}[{base}];")
                # write through an in-bounds pointer offset: modifies arr[base+k]
                lines.append(f"{ind}*({nm} {self.ptr_off(base, size)}) = "
                             f"({ety[0]})({self.expr(scope, ety, 2)});")
                self.array_ptrs.append((nm, arr, base, ety, size))
            elif k < 0.76 and scope:                                   # pointer to a scalar local
                v, vty = r.choice(scope); nm = f"pt{self.n}"; self.n += 1
                lines.append(f"{ind}{vty[0]}* {nm} = &{v};")
                lines.append(f"{ind}*{nm} = ({vty[0]})({self.expr(scope, vty, 2)});")
                self.ptrs.append((nm, vty))
            elif k < 0.78 and self.classes:                            # new class object + populate
                C, ivars, mixTy = r.choice(self.classes)
                nm = f"o{self.n}"; self.n += 1
                lines.append(f"{ind}{C}* {nm} = new {C}();")
                args = ", ".join(f"({ty[0]})({self.expr(scope, ty, 2)})" for iv, ty in ivars)
                lines.append(f"{ind}{nm}.setvals({args});")   # ivar_i := arg_i (deterministic)
                self.objects.append((nm, C, ivars, mixTy))
            elif k < 0.81 and self.hierarchies:                        # base* = new Derived() (vtable)
                base, bivars, vgetTy, derived = r.choice(self.hierarchies)
                D = r.choice(derived); nm = f"br{self.n}"; self.n += 1
                lines.append(f"{ind}{base}* {nm} = new {D}();")   # base ref, derived instance
                args = ", ".join(f"({ty[0]})({self.expr(scope, ty, 2)})" for iv, ty in bivars)
                lines.append(f"{ind}{nm}.setb({args});")         # set inherited ivars (runtime)
                self.base_refs.append((nm, base, bivars, vgetTy))
            elif k < 0.82 and self.multiret and any(
                    sum(1 for v in scope if v[1] == m[1]) >= 2 for m in self.multiret):
                # multi-return unpack: (a, b) = fn(...) into two existing vars
                ms = [m for m in self.multiret if sum(1 for v in scope if v[1] == m[1]) >= 2]
                nm, ty, npar = r.choice(ms)
                dests = r.sample([v[0] for v in scope if v[1] == ty], 2)
                args = ", ".join(self.expr(scope, ty, 2) for _ in range(npar))
                lines.append(f"{ind}({dests[0]}, {dests[1]}) = {nm}({args});")
            elif k < 0.84:                                             # if / else
                v, vty = r.choice(scope)
                lines.append(f"{ind}if ({self.cond(scope)}) {{ {v} = ({vty[0]})"
                             f"({self.expr(scope, vty, 2)}); }}")
                lines.append(f"{ind}else {{ {v} = ({vty[0]})({self.expr(scope, vty, 2)}); }}")
            elif k < 0.89:                                             # bounded while loop
                v, vty = r.choice(scope); K = r.randint(2, 6)
                i = f"wc{self.n}"; self.n += 1
                inner = scope + [(i, ("i16", 16, True))]
                lines.append(f"{ind}i16 {i} = (i16)0;")
                lines.append(f"{ind}while ({i} < (i16){K}) {{ {v} = ({vty[0]})"
                             f"({self.expr(inner, vty, 2)}); {i} = {i} + (i16)1; }}")
            elif k < 0.93:                                             # switch (u8 selector 0-3)
                v, vty = r.choice(scope)
                sel = self.expr(scope, ("u8", 8, False), 2)
                lines.append(f"{ind}switch (({sel}) & (u8)3) {{")
                for c in range(4):
                    lines.append(f"{ind}    case {c}: {v} = ({vty[0]})"
                                 f"({self.expr(scope, vty, 2)}); break;")
                lines.append(f"{ind}    default: break;")
                lines.append(f"{ind}}}")
            else:                                                       # bounded for-loop
                v, vty = r.choice(scope); K = r.randint(2, 6)
                i = f"lc{self.n}"; self.n += 1     # not i{n}: i8/i16/i32 are type names
                inner = scope + [(i, ("i16", 16, True))]
                head = (f"{ind}for (i16 {i} = (i16)0; {i} < (i16){K}; "
                        f"{i} = {i} + (i16)1) ")
                if depth > 0 and r.random() < 0.4:    # NESTED loop body
                    j = f"lc{self.n}"; self.n += 1; K2 = r.randint(2, 4)
                    inner2 = inner + [(j, ("i16", 16, True))]
                    lines.append(head + "{")
                    lines.append(f"{ind}    for (i16 {j} = (i16)0; {j} < (i16){K2}; "
                                 f"{j} = {j} + (i16)1) {{ {v} = ({vty[0]})"
                                 f"({self.expr(inner2, vty, 2)}); }}")
                    lines.append(f"{ind}}}")
                else:
                    lines.append(head + f"{{ {v} = ({vty[0]})({self.expr(inner, vty, 2)}); }}")
        return lines

    # Every scalar leaf of a struct value as (access_path, scalar_ty), recursing
    # into struct-typed fields (a field's ty is a typename string when nested).
    def struct_leaves(self, prefix, fields):
        types = dict(self.struct_types); out = []
        for fn, fty in fields:
            path = f"{prefix}.{fn}"
            if isinstance(fty, str): out += self.struct_leaves(path, types[fty])
            else:                    out.append((path, fty))
        return out

    def gen_struct_types(self, k):
        r = self.rng; out = []
        for _ in range(k):
            tn = f"S{len(self.struct_types)}"
            # a field may be an earlier ALL-SCALAR struct (one level of nesting)
            simple = [t[0] for t in self.struct_types
                      if all(not isinstance(ft, str) for _, ft in t[1])]
            fields = []
            for i in range(r.randint(2, 4)):
                if simple and r.random() < 0.25: fields.append((f"f{i}", r.choice(simple)))
                else:                            fields.append((f"f{i}", self.ty()))
            self.struct_types.append((tn, fields))
            out.append("struct " + tn + " { " +
                       " ".join((f"{ft} {fn};" if isinstance(ft, str) else f"{ft[0]} {fn};")
                                for fn, ft in fields) + " }")
            nested = any(isinstance(ft, str) for _, ft in fields)
            if not nested:        # maker only for all-scalar structs (sret return)
                mk = f"mk{tn}"
                params = ", ".join(f"{ft[0]} a{i}" for i, (fn, ft) in enumerate(fields))
                asg = " ".join(f"rr.{fn} = a{i};" for i, (fn, ft) in enumerate(fields))
                out.append(f"{tn} {mk}({params}) {{ {tn} rr; {asg} return rr; }}")
                self.struct_makers[tn] = mk
            # consumer: combine EVERY scalar leaf (exercises the struct-arg ABI)
            rty = self.ty(); cn = f"use{tn}"
            combine = " + ".join(f"({rty[0]})({p})" for p, _ in self.struct_leaves("s", fields))
            out.append(f"{rty[0]} {cn}({tn} s) {{ return ({rty[0]})({combine}); }}")
            self.struct_consumers.append((cn, tn, rty))
        return out

    def program(self, nstmts):
        r = self.rng
        lines = ['#import "Stdio.xc"', ""]
        if self.f_exc:
            lines[1:1] = ['#import "Error.xc"']
        if self.f_par:
            lines[1:1] = ['#import "Par.xc"']
        if self.f_lib:
            lines[1:1] = ['#import "Foundation.xc"']
        if self.f_float:
            # A float prints as its bits; any NaN as one pattern, because a
            # NaN's sign and payload are not portable (the owner's rule).
            lines += ["// fuzz:float — IEEE back ends only",
                      "u32 fb32(f32 x) { if (x != x) return (u32)$7FC00000; return *(u32*)&x; }",
                      "u32 fb64h(f64 x) { if (x != x) return (u32)$7FF80000; u64 u = *(u64*)&x; return (u32)(u >> (u64)32); }",
                      "u32 fb64l(f64 x) { if (x != x) return (u32)0; u64 u = *(u64*)&x; return (u32)u; }",
                      "u32 fb16(f16 x) { if (x != x) return (u32)$7E00; return (u32)*(u16*)&x; }",
                      "u32 fbb16(bf16 x) { if (x != x) return (u32)$7FC0; return (u32)*(u16*)&x; }",
                      "f64 fin(f64 x) { if (x != x) return 0.0; if (x > 100.0) return 100.0; if (x < -100.0) return -100.0; return x; }", ""]
        lines += self.gen_struct_types(r.randint(1, 2))
        for _ in range(r.randint(0, 3)):     # globals FIRST so functions can use them
            ty = self.ty(); g = f"g{len(self.globals)}"
            lines.append(f"{ty[0]} {g};"); self.globals.append((g, ty))
        if self.useVec:                      # global arrays for the vector loops
            lines += self.gen_global_arrays(r.randint(2, 3))
        lines += self.gen_classes(r.randint(1, 3))   # classes (before functions/main)
        lines += self.gen_hierarchies(r.randint(1, 2))   # inheritance + virtual dispatch
        if self.useDeep:  lines += self.gen_chains(1)        # 3-4 level chain + overrides
        if self.useProto: lines += self.gen_protocols(1)     # protocol + conformers
        if self.f_exc:    lines += ["u16 live;"]
        lines += self.gen_tracked_classes(r.randint(1, 2))   # ARC dealloc-count classes
        if self.useWeak:  lines += self.gen_weak_classes(1)  # weak back-pointers
        lines += self.gen_churn()                     # the ARC churn function
        if self.f_exc:    lines += self.gen_errors()  # throws functions + error classes
        if self.weakers:  lines += self.gen_weak_probe()
        gca = self.gen_class_global_array() if self.useGArr else []
        lines += gca
        for _ in range(r.randint(0, 3)):     # a few leaf helper functions
            lines.append(self.gen_func())
        for _ in range(r.randint(0, 2)):     # a few multi-return functions
            lines.append(self.gen_multiret())
        if self.useObjFn: lines += self.gen_objfns(1)   # object args + object returns
        if self.useNest:                     # nests that return from inside (--nest)
            for _ in range(r.randint(1, 2)):
                lines.append(self.gen_nestfn())
        tdAt = len(lines)                    # body-hoisted typedefs land here
        lines += ["", "void main(void)", "{"]
        scope = []
        # seed every global first (read-before-write, deterministic)
        for g, gty in self.globals:
            lines.append(f"    {g} = ({gty[0]})({self.lit(gty)});")
        for nm, ety, size in self.garrays:   # and every global array element
            lines.append(f"    for (i16 gi{self.n} = (i16)0; gi{self.n} < (i16){size}; "
                         f"gi{self.n} = gi{self.n} + (i16)1) "
                         f"{{ {nm}[gi{self.n}] = ({ety[0]})(gi{self.n} * (i16){r.randint(1,7)} "
                         f"+ (i16){r.randint(0,9)}); }}")
            self.n += 1
        for ctr in self.dcounters:                     # zero the ARC dealloc counters
            lines.append(f"    {ctr} = (u16)0;")
        if self.f_exc:
            lines += ["    live = (u16)0;", "    gdef = (u16)0;"]
        if self.f_float:
            for _ in range(r.randint(3, 6)):
                fty = r.choice(self.FTYPES); nm = f"fv{len(self.fvars)}"
                lines.append(f"    {fty} {nm} = {self.flit(fty)};")
                self.fvars.append((nm, fty))
        if self.weakers:
            wv = self.fresh(scope, ("u16", 16, False))
            lines.append(f"    u16 {wv} = weakprobe();")
            for i in range(len(self.weakers)):         # each target died with the probe
                nv = self.fresh(scope, ("u16", 16, False))
                lines.append(f"    u16 {nv} = (u16)0;")
                lines.append(f"    if (gw{i} == 0) {{ {nv} = (u16)1; }}")
        if gca:
            gv = self.fresh(scope, ("u16", 16, False))
            lines.append(f"    u16 {gv} = gcafill();")
        lines += self.block(scope, 1, 2, nstmts)
        if self.throwers and scope:                    # tries that certainly run
            for _ in range(r.randint(1, 3)):
                lines += self.st_try(scope, "    ", 1)
        if self.f_tensor:
            lines += ["// fuzz:tensor — not on xt6502"] + self.gen_tensor(scope)
        if self.f_lib:
            lines[tdAt:tdAt] = self.gen_lib_decls()
            lines += self.gen_lib(scope)
        if self.f_par:
            ppre, pcode = self.gen_par(scope)
            lines[tdAt:tdAt] = ppre + ["// fuzz:par — no par runtime on xt6502"]
            lines += pcode
        for _ in range(r.randint(1, 3)):               # churn: create+release tracked objects
            lines.append("    churn();")
        # Print every observable as u32 (%lu is 32-bit by contract), so one
        # format covers every width; a 64-bit value prints as its two halves.
        U16 = ("u16", 16, False)
        printables = list(scope)
        printables += list(self.globals)
        printables += [(f"{a[0]}[{j}]", a[1]) for a in self.arrays for j in range(a[2])]
        printables += [(f"{a[0]}[{j}]", a[1]) for a in self.garrays for j in range(a[2])]
        printables += [(p, t) for s in self.struct_vars
                       for p, t in self.struct_leaves(s[0], s[2])]
        printables += [(p, t) for a in self.struct_arrays for j in range(a[2])
                       for p, t in self.struct_leaves(f"{a[0]}[{j}]", a[3])]
        printables += [(f"{o[0]}.{iv}", t) for o in self.objects for iv, t in o[2]]
        printables += [(f"{b[0]}.{iv}", t) for b in self.base_refs for iv, t in b[2]]
        printables += [(f"{b[0]}.vget()", b[3]) for b in self.base_refs]  # virtual dispatch
        printables += [(f"{c[0]}.who()", c[3]) for c in self.chain_refs]  # deep-chain dispatch
        printables += [(f"{p[0]}.{m[0]}()", m[1]) for p in self.proto_refs
                       for m in p[2] if not m[2]]                         # protocol dispatch
        printables += [(d, U16) for d in self.dcounters]   # ARC dealloc counts (oracle)
        if self.f_exc:
            printables += [("live", U16), ("gdef", U16)]
        FB = {"f32": ["fb32"], "f64": ["fb64h", "fb64l"], "f16": ["fb16"], "bf16": ["fbb16"]}
        printables += [(f"{h}({v})", ("u32", 32, False)) for v, t in self.fvars for h in FB[t]]
        cols = []
        for e, t in printables:
            if t[1] == 64:      # two u32 halves — %lu cannot carry a 64-bit value
                cols.append(f"(u32)(({e}) >> ({t[0]})32)")
                cols.append(f"(u32)({e})")
            else:
                cols.append(f"(u32)({e})")
        for i in range(0, len(cols), 6):
            ch = cols[i:i+6]
            fmt = " ".join("%lu" for _ in ch)
            lines.append(f'    Stdio.printf("{fmt}\\n", {", ".join(ch)});')
        lines += ["    return;", "}", ""]
        if self.typedefs:            # hoist body-created typedefs to module scope
            lines[tdAt:tdAt] = self.typedefs
        # Last: a zero divisor can come from anywhere in the program, main's
        # body included, which is generated after the header above.
        if self.divzero:
            lines += ["// fuzz:divzero — a divisor may be 0 (exit 70); not on xt6502, which reports no site"]
        return "\n".join(lines)

# ── running one backend ─────────────────────────────────────────────────────
def run_backend(spec, src, workdir, timeout=20):
    """spec is (backend, opt) or (backend, opt, "2") for the XCC2 compiler.
    Returns (status, output). status: 'ok' | 'compile' | 'run' | 'timeout'."""
    name, opt = spec[0], spec[1]
    second = len(spec) > 2
    builder, ext = BACKENDS[name]
    out = os.path.join(workdir, f"{name}-O{opt}{'-2' if second else ''}{ext}")
    cargv, rargv, artifact = builder(src, out, opt)
    if second:
        cargv = [XCC2] + cargv[1:]
    # Run from the repo ROOT: the xt6502 subprocess pipeline (xcc-cg-6502) reads its
    # runtime harness (tests/corpus/xt6502-corpus-harness.asm — where _u32LShr etc.
    # live) and the support/ asm tree via CWD-relative paths. Invoked from anywhere
    # else the harness reads empty, xt6502 emits `JSR $0000` for those routines, and
    # every program that uses one prints nothing → a flood of bogus xt6502-empty
    # "divergences". src/out are absolute (tempdir), so cwd only steers resolution.
    try:
        c = subprocess.run(cargv, capture_output=True, timeout=120, text=True, cwd=ROOT)
    except subprocess.TimeoutExpired:
        return ("compile", "compile-timeout")
    if c.returncode != 0 or not os.path.exists(artifact):
        # Keep the TAIL — the actual error line trails any warnings (and the
        # capacity-limit skip detection keys off it).
        return ("compile", (c.stderr or c.stdout or "").strip()[-1500:])
    # Wine spins up wineserver on a cold prefix and can exceed a tight timeout
    # under parallel load — a startup cost, not a hang; a qemu run pays a whole
    # kernel boot. Give both headroom.
    runTimeout = timeout * 6 if (name in SLOW or "win64" in name) else timeout
    try:
        rr = subprocess.run(rargv, capture_output=True, timeout=runTimeout, text=True, cwd=ROOT)
        # Wine ends every process from wineserver with a SIGKILL as part of
        # ExitProcess; under load that kill can land before the process's own
        # exit, and a clean run reports -9 (caught with a signal_generate
        # tracepoint: the sender is always wineserver). A real crash fails
        # the same way again; a lost race does not, so a -9 under wine gets
        # one more run.
        if rr.returncode == -9 and "win64" in name:
            rr = subprocess.run(rargv, capture_output=True, timeout=runTimeout, text=True, cwd=ROOT)
    except subprocess.TimeoutExpired:
        # A run can miss the limit when the host is loaded (a par program's
        # threads at a load of 40 or more): the campaign reported such runs as
        # findings that ran clean again at once. One more run with three times
        # the limit tells the two apart; a real hang times out again.
        try:
            rr = subprocess.run(rargv, capture_output=True, timeout=runTimeout * 3, text=True, cwd=ROOT)
        except subprocess.TimeoutExpired:
            return ("timeout", "run-timeout (likely infinite loop)")
    # xt6502's exit code is the ACCUMULATOR at the final BRK — sim6502.c calls it
    # "the program's DOS return value". A generated program is `void main(void)`,
    # so A holds whatever the last instruction left there and the rc is noise: two
    # perfectly good programs reported rc=234 and rc=77 and were chased as wild
    # stores. (The `SDATA_WRITE` lines they print are a leftover PROBE in the
    # simulator too — it traces every write to $D8A0-$D8B4, which is
    # __sdata_Stdio's own field range, i.e. entirely normal traffic.) Judge this
    # backend on its OUTPUT: a real crash truncates it, which the differential
    # sees, and a real hang still trips the timeout.
    # An integer divide by zero stops the program with exit 70 and
    # "xcc: <file>:<line>:<col>: integer division by zero" (#1030), on stderr
    # or, where the target has one console, in the output itself. That is the
    # program's defined behaviour: its output up to there, then the site.
    dz = re.search(r":(\d+):(\d+): integer division by zero", (rr.stderr or "") + "\n" + (rr.stdout or ""))
    if dz and (rr.returncode == 70 or name == "xt6502"):
        out = "\n".join(l for l in rr.stdout.splitlines() if "integer division by zero" not in l)
        return ("ok", (out + "\n" if out else "") + f"DIVZERO {dz.group(1)}:{dz.group(2)}\n")
    if rr.returncode != 0 and name != "xt6502":
        return ("run", f"rc={rr.returncode} {rr.stderr.strip()[:200]}")
    return ("ok", rr.stdout)

# Compile errors that mean "this program is too big for THIS backend" — an
# expected per-target capacity difference, not a miscompile. Skip such programs.
# Set in main() when the leg includes xt6502: the generator then keeps frames
# to realistic 6502 sizes (gen_lib_decls' bigframe).
XT_SIZES = False

CAPACITY_LIMITS = (
    "frame budget",                  # arm64 16K / m68k 32K / xt6502 119 (#408)
    "frame:softstack",               # xt6502: one frame larger than the layout's [stack] region (#1127)
    "unsupported: frame:budget",     # the same, as the back end's unsupported reason spells it
    "exceeds the declared .code",    # xt6502 banked code-region overflow
    "SP-relative offset",            # xt6502 +N,SP past +127 (#409)
    "past the xt's signed-8-bit",    # xt6502 (#409)
    "past the +127 a d,SP operand",  # xt6502: the same, as the back end words it now
    "119-byte budget",               # xt6502 frame ("exceeds 119-byte budget", ±"the")
    "struct return wider than",      # xt6502: sret >16 bytes is unimplemented, not wrong
    "unsupported: Return:aggwidth",  # the same, as the back end's unsupported reason spells it
    "bank page size",                # xt6502: one banked segment larger than a bank page
    "byte code bank",                # xt6502: one function larger than a code bank (the reference's words)
)
def is_capacity_limit(out):
    return any(p in out for p in CAPACITY_LIMITS)

def test_one(seed, backends, verbose=False):
    rng = random.Random(seed)
    prog = Gen(rng).program(rng.randint(4, 14))
    wd = tempfile.mkdtemp(prefix="xtfuzz_")
    try:
        src = os.path.join(wd, "p.xc")
        open(src, "w").write(prog)
        results = {b: run_backend(b, src, wd) for b in backends}
        # A capacity-limit compile error means "too big for THIS variant" — an
        # expected per-target (and per -O level) capacity difference, not a
        # miscompile. Drop just that variant; the rest still form a differential.
        capped = {b for b, (st, out) in results.items()
                  if st == "compile" and is_capacity_limit(out)}
        # A float program runs only where floats are IEEE: not on xt6502. A
        # par program needs the par runtime, which xt6502 and m68k lack.
        if "// fuzz:float" in prog or "// fuzz:par" in prog or "// fuzz:tensor" in prog or "// fuzz:divzero" in prog:
            capped |= {b for b in results if b[0] == "xt6502"}
        # Tensor expressions run as par kernels, so tensors need it as well.
        if "// fuzz:par" in prog or "// fuzz:tensor" in prog:
            capped |= {b for b in results if b[0] == "m68k"}
        usable = {b: r for b, r in results.items() if b not in capped}
        if len(usable) < 2:
            return ("SKIP", seed, prog, results)
        oks = {b: out for b, (st, out) in usable.items() if st == "ok"}
        bad = {b: (st, out) for b, (st, out) in usable.items() if st != "ok"}
        # a finding: any non-ok backend, or any disagreement among the ok ones
        outs = set(oks.values())
        # the live-object oracle: a LEAK line is wrong even where all agree
        diverge = len(outs) > 1 or any(w in o for o in outs for w in ("LEAK", "PARDIFF", "TENSORDIFF", "LIBDIFF"))
        if bad or diverge:
            return ("FINDING", seed, prog, results)
        return ("OK", seed, prog, results)
    finally:
        shutil.rmtree(wd, ignore_errors=True)

_DECL_RE = re.compile(r"^\s{4}(\w+)\s+(\w+)(\[\d+\])?;\s*$")
_ASSIGN_RE = re.compile(r"^\s*([A-Za-z_]\w*(?:\[\d+\])?(?:\.\w+)*)\s*=[^=]")

def _reads_uninitialised(prog):
    """True if main reads storage nothing ever wrote.

    The GENERATOR never emits that — it initialises every array element and
    struct field right after the declaration — but the REDUCER can create it by
    deleting the initialising lines, and a program that reads uninitialised
    stack is entitled to differ between two -O levels or two back ends. Without
    this guard a real miscompile reduces to `S0 sa[2];` plus a printf of it,
    which proves nothing.

    The check is PER PATH, not per variable: one surviving `sa[0].f0 = …` does
    not make `sa[1].f0` initialised. An assignment to any PREFIX counts, so a
    whole-struct `st = mk(…)` covers `st.f0`. Module scope is exempt — globals
    and ivars are zero-init."""
    lines = prog.split("\n")
    try:      start = next(i for i, l in enumerate(lines) if l.startswith("void main("))
    except StopIteration: return False
    body = lines[start:]
    decls, declLines = [], set()
    for i, l in enumerate(body):
        m = _DECL_RE.match(l)
        if m: decls.append(m.group(2)); declLines.add(i)
    if not decls: return False
    targets = {m.group(1) for m in (_ASSIGN_RE.match(l) for l in body) if m}
    scan = "\n".join(l for i, l in enumerate(body) if i not in declLines)
    for name in decls:
        for m in re.finditer(r"\b" + re.escape(name) + r"(?:\[\d+\])?(?:\.\w+)*", scan):
            path = m.group(0)
            if not any(path == t or path.startswith(t + ".") or path.startswith(t + "[")
                       for t in targets):
                return True
    return False

def _interesting(prog, backends, want):
    """True iff the program still shows the SAME kind of finding it started with.
    `want` is 'diverge' (all backends run, outputs disagree) or '<status>:<name>'
    — that backend still fails the same way while some other still builds+runs.
    A build failure or a crash is a finding too, and the old minimiser could
    only ever shrink a divergence."""
    if _reads_uninitialised(prog): return False
    wd = tempfile.mkdtemp(prefix="xtfuzzmin_")
    try:
        src = os.path.join(wd, "p.xc"); open(src, "w").write(prog)
        res = {b: run_backend(b, src, wd) for b in backends}
        if want == "diverge":
            if any(st != "ok" for st, _ in res.values()): return False
            return len({out for _, out in res.values()}) > 1
        status, target = want.split(":", 1)
        hit = next((r for b, r in res.items() if label(b) == target), None)
        if not hit or hit[0] != status: return False
        if status == "compile" and is_capacity_limit(hit[1]): return False
        return any(st == "ok" for b, (st, _) in res.items() if label(b) != target)
    finally:
        shutil.rmtree(wd, ignore_errors=True)

def minimize(seed, backends):
    """Delta-debug the WHOLE program — declarations, classes and print statements
    included. Removing a line that something later needs simply fails to compile,
    which is not the finding, so the line stays: no dependency tracking needed."""
    rng = random.Random(seed); prog = Gen(rng).program(rng.randint(4, 14))
    wd = tempfile.mkdtemp(prefix="xtfuzzmin_")
    try:
        src = os.path.join(wd, "p.xc"); open(src, "w").write(prog)
        res = {b: run_backend(b, src, wd) for b in backends}
    finally:
        shutil.rmtree(wd, ignore_errors=True)
    want = None
    if all(st == "ok" for st, _ in res.values()):
        if len({out for _, out in res.values()}) > 1: want = "diverge"
    else:
        bad = [b for b, (st, out) in res.items()
               if st != "ok" and not (st == "compile" and is_capacity_limit(out))]
        if bad and any(st == "ok" for st, _ in res.values()):
            want = res[bad[0]][0] + ":" + label(bad[0])
    if not want: return None            # nothing reproducible to shrink
    lines = prog.split("\n")
    if not _interesting("\n".join(lines), backends, want): return None
    # Coarse to fine: drop contiguous chunks, halving the chunk size each round,
    # so a 150-line program does not need 150 compiles per removed line.
    n = max(1, len(lines) // 4)
    while n >= 1:
        i = len(lines) - n
        while i >= 0:
            cand = lines[:i] + lines[i+n:]
            if cand and _interesting("\n".join(cand), backends, want):
                lines = cand; i = min(i, len(lines) - n)
            else:
                i -= 1
        n //= 2
    return "\n".join(lines)

def label(spec): return f"{spec[0]}@O{spec[1]}" + ("/2" if len(spec) > 2 else "")

def save_finding(seed, prog, results):
    d = os.path.join(FIND, str(seed)); os.makedirs(d, exist_ok=True)
    open(os.path.join(d, "prog.xc"), "w").write(prog)
    with open(os.path.join(d, "results.txt"), "w") as f:
        for b, (st, out) in results.items():
            f.write(f"=== {label(b)}: {st} ===\n{out}\n\n")
    return d

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("-n", type=int, default=200)
    ap.add_argument("--start", type=int, default=1)
    ap.add_argument("--only", default="arm64,xt6502,m68k,wasm32",
                    help="backends; each may carry an explicit level, e.g. arm64@0")
    ap.add_argument("--opt", default="3",
                    help="optimisation level(s) for backends given without one. "
                         "'0,3' compares every backend at BOTH levels — the "
                         "sharpest check of the shared IR optimiser.")
    ap.add_argument("-j", type=int, default=4, help="programs tested in parallel")
    ap.add_argument("--reduce", type=int, default=0, help="minimize the finding at this seed and print it")
    ap.add_argument("--nest", action="store_true",
                    help="steer programs toward deep loop nests with break, continue "
                         "and early return (a seed gives a different program with it)")
    ap.add_argument("-v", action="store_true")
    a = ap.parse_args()
    global NEST
    NEST = a.nest
    levels = [o for o in a.opt.split(",") if o]
    backends = []
    for spec in a.only.split(","):
        if not spec: continue
        if "@" in spec:
            s = parse_spec(spec, levels[0])
            if s and s not in backends: backends.append(s)
        else:
            for o in levels:
                s = parse_spec(spec, o)
                if s and s not in backends: backends.append(s)
    if not backends:
        print(f"no known backends in --only (known: {', '.join(BACKENDS)})"); return 2
    global XT_SIZES
    XT_SIZES = any(b[0].startswith("xt6502") for b in backends)
    if XCC2:
        backends += [(b, o, "2") for b, o in backends]
    if any("win64" in b[0] for b in backends) and os.path.exists(WINE):
        # Initialise the Wine prefix once so the first real run is not charged its
        # (multi-second) cold-start cost.
        try: subprocess.run([WINE, "--version"], capture_output=True, timeout=120)
        except Exception: pass
    if a.reduce:
        m = minimize(a.reduce, backends)
        print(m if m else "// could not isolate to a single value (multi-value interaction)")
        return 0
    print(f"backends: {' '.join(label(b) for b in backends)}", file=sys.stderr)
    findings = 0; skipped = 0; done = 0
    seeds = [a.start + i for i in range(a.n)]
    def report(verdict, s, prog, results):
        nonlocal findings, skipped, done
        done += 1
        if verdict == "FINDING":
            findings += 1
            d = save_finding(s, prog, results)
            summ = " ".join(f"{label(b)}={results[b][0]}" for b in backends)
            print(f"[seed {s}] FINDING  {summ}  -> {d}", flush=True)
        elif verdict == "SKIP":
            skipped += 1
            if a.v: print(f"[seed {s}] skip (capacity limit)")
        elif a.v:
            print(f"[seed {s}] ok")
        if done % 25 == 0:
            print(f"  ... {done}/{a.n} done, {findings} findings, {skipped} skipped",
                  file=sys.stderr, flush=True)
    if a.j > 1:
        from concurrent.futures import ThreadPoolExecutor
        with ThreadPoolExecutor(max_workers=a.j) as ex:
            for r in ex.map(lambda s: test_one(s, backends, a.v), seeds):
                report(*r)
    else:
        for s in seeds:
            report(*test_one(s, backends, a.v))
    print(f"\nDone: {a.n} programs, {findings} findings, {skipped} skipped (capacity).")
    return 1 if findings else 0

if __name__ == "__main__":
    sys.exit(main())
