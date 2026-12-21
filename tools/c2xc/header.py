"""c2xc --header: xc declarations from a C header (c-blocks.md §2.1).

    c2xc.py --header [--from DIR]... [--sysroot SDK] [-D name[=v]]... -o out.xc header.h

Reads the REAL header (the system's, not c2xc's fake libc), and writes what
an xc program needs to call the library it declares:

  * each function prototype as a bodyless declaration, with C's types in xc
    spelling. A Blocks-ABI block parameter (`void (^handler)(xpc_object_t)`)
    becomes `cblock handler void(pointer)`, so a program passes an ordinary
    xc block. Opaque object types (`dispatch_queue_t`, `xpc_object_t`) are
    `pointer`;
  * each integer constant (an enumerator, or a `#define` whose value is an
    integer constant expression) as a `#define`;
  * each extern object as an `extern` (a struct object, which programs only
    take the address of, as `u8`), and a `#define NAME (&object)` macro as
    `((pointer)&object)`.

Only declarations from files under a --from directory are written (default:
the header's own directory), so the C library underneath is not repeated.
Anything it cannot translate (a struct passed by value, a block taking a
struct) is left out with a note naming it, never mistranslated. Inline
functions in the header are not exported symbols, so they are left out too.
"""
import os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "vendor"))
from pycparser import c_parser, c_ast

XC_RESERVED = set("""asm auto bool break case catch class continue default defer delete double else enum
extern false final float for global i8 i16 i32 i64 if in inline new optional pointer protocol register release
retain return sizeof static string struct switch throw throws true try typedef u8 u16 u32 u64 use void volatile while
callback block cblock self super init dealloc va_start va_arg va_end clobbers Object String Array Map Set Data Number step
main""".split())

# What clang leaves in preprocessed system headers that pycparser cannot read.
DROP_WORDS = r"\b(_Nonnull|_Nullable|_Null_unspecified|__nonnull|__nullable|__null_unspecified|__restrict|restrict|__extension__|_Noreturn|__unused|__inline__|__inline|__kindof)\b"


def _strip_balanced(text, word):
    """Remove every `word(...)` (balanced parentheses) from text."""
    out = []; i = 0; n = len(text)
    pat = re.compile(r"\b" + re.escape(word) + r"\s*\(")
    while True:
        m = pat.search(text, i)
        if not m: out.append(text[i:]); break
        out.append(text[i:m.start()])
        j = m.end(); depth = 1
        while j < n and depth:
            if text[j] == "(": depth += 1
            elif text[j] == ")": depth -= 1
            j += 1
        i = j
    return "".join(out)


def _drop_function_bodies(text):
    """Top-level function definitions (header inline functions) become
    nothing; everything else is kept. Line markers are kept as they are."""
    out = []; cur = []; depth = 0; i = 0; n = len(text)
    bol = True
    while i < n:
        c = text[i]
        if bol and c == "#":
            j = text.find("\n", i)
            j = n if j < 0 else j + 1
            if depth == 0 and not "".join(cur).strip():
                out.append("".join(cur)); cur = []; out.append(text[i:j])
            else:
                cur.append(text[i:j])
            i = j; bol = True; continue
        bol = (c == "\n")
        cur.append(c)
        if c == "{": depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                chunk = "".join(cur)
                # a function body ends the chunk at `}` with `)` before its `{`
                head = chunk[:chunk.find("{")]
                k = i + 1
                while k < n and text[k] in " \t\n": k += 1
                if head.rstrip().endswith(")") and not re.search(r"\b(struct|union|enum)\b[^;{]*$", head):
                    cur = []; i += 1; continue
        elif c == ";" and depth == 0:
            out.append("".join(cur)); cur = []
        i += 1
    out.append("".join(cur))
    return "".join(out)


def clean(text):
    for w in ("__attribute__", "__asm__", "__asm", "__declspec", "__typeof__", "_Alignas", "__swift_name"):
        text = _strip_balanced(text, w)
    text = re.sub(DROP_WORDS, "", text)
    text = text.replace("__builtin_va_list", "char *")
    # 128-bit integers only appear in structs of other headers (never written)
    text = re.sub(r"\b__u?int128_t\b", "unsigned long long", text)
    text = re.sub(r"\b(unsigned\s+)?__int128\b", "unsigned long long", text)
    text = re.sub(r"\benum\s+(\w+\s*)?:\s*[\w ]+\{", lambda m: "enum " + (m.group(1) or "") + "{", text)
    # A block declarator `(^name)` / `(^)`: a pointer marked `volatile`, which
    # no system header puts on a function pointer, so the converter can tell.
    text = re.sub(r"\(\s*\^", "(* volatile ", text)
    text = re.sub(r"\binline\b", "", text)
    return _drop_function_bodies(text)


def preprocess(path, sysroot, defs, macros=False):
    cmd = ["clang", "-E", "-Wno-everything", "-DOS_OBJECT_USE_OBJC=0", "-D__BLOCKS__=1"]
    if sysroot: cmd += ["-isysroot", sysroot]
    for d in defs: cmd += ["-D" + d]
    if macros: cmd += ["-dD"]
    cmd += ["-x", "c", path]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode: sys.exit("c2xc --header: cpp failed on %s:\n%s" % (path, r.stderr))
    return r.stdout


def _under(f, dirs):
    # "<built-in>" and "<command line>" are no file, wherever the run is
    if not f or f.startswith("<"): return False
    f = os.path.realpath(f)
    return any(f.startswith(os.path.realpath(d) + os.sep) for d in dirs)


class Header:
    def __init__(self, from_dirs):
        self.from_dirs = from_dirs
        self.typedefs = {}       # name -> type node chain
        self.notes = []
        self.lines = []
        self.uses_cblock = False
        self.externs = set()
        self.consts = {}         # name -> int, in order
        self.seen = set()
        self.unions = {}         # tag -> its definition

    def note(self, msg):
        self.notes.append(msg)

    # ── types ──────────────────────────────────────────────────────────────
    def resolve(self, node):
        """Follow typedef names to their declarators (one step at a time)."""
        while isinstance(node, c_ast.TypeDecl) and isinstance(node.type, c_ast.IdentifierType) \
                and len(node.type.names) == 1 and node.type.names[0] in self.typedefs:
            node = self.typedefs[node.type.names[0]]
        return node

    def scalar(self, names):
        s = set(names)
        if "void" in s: return "void"
        if "_Bool" in s or "bool" in s: return "bool"
        if "float" in s: return "float"
        if "double" in s: return "double"
        u = "unsigned" in s
        if "char" in s: return "u8" if u or "signed" not in s else "i8"
        if "short" in s: return "u16" if u else "i16"
        if names.count("long") >= 1: return "u64" if u else "i64"
        if "int" in s or u or "signed" in s: return "u32" if u else "i32"
        return None

    def xc(self, node, where):
        """The xc spelling of a type chain, or None (with a note) when it has none."""
        node = self.resolve(node)
        if isinstance(node, c_ast.Typename) or isinstance(node, c_ast.Decl):
            return self.xc(node.type, where)
        if isinstance(node, c_ast.TypeDecl):
            t = node.type
            if isinstance(t, c_ast.IdentifierType):
                s = self.scalar(t.names)
                if s is None: self.note("%s: unknown type %s" % (where, " ".join(t.names))); return None
                return s
            if isinstance(t, c_ast.Enum): return "i32"
            if isinstance(t, c_ast.Union) and self.all_pointers(t):
                # a union of object pointers (dispatch_object_t, xpc's): one
                # word, passed as the pointer it holds
                return "pointer"
            if isinstance(t, (c_ast.Struct, c_ast.Union)):
                self.note("%s: a struct or union by value" % where); return None
            return None
        if isinstance(node, c_ast.PtrDecl):
            to = self.resolve(node.type)
            if "volatile" in (node.quals or []) and isinstance(to, c_ast.FuncDecl):
                sig = self.block_sig(to, where)
                if sig is None: return None
                return ("cblock", sig)
            if isinstance(to, c_ast.FuncDecl): return "pointer"
            if isinstance(to, c_ast.TypeDecl) and isinstance(to.type, c_ast.IdentifierType):
                s = self.scalar(to.type.names)
                if s and s != "void": return s + "*"
            if isinstance(to, c_ast.PtrDecl):
                inner = self.xc(to, where)
                if isinstance(inner, str) and inner.endswith("*") and inner != "pointer": return inner + "*"
            return "pointer"
        if isinstance(node, c_ast.ArrayDecl):
            inner = self.xc(node.type, where)
            return (inner + "*") if isinstance(inner, str) and inner not in ("void",) else "pointer"
        if isinstance(node, c_ast.FuncDecl):
            return "pointer"
        return None

    def all_pointers(self, u):
        if u.decls is None:
            u = self.unions.get(u.name, u)
        if not u.decls: return False
        return all(isinstance(self.resolve(d.type), c_ast.PtrDecl) for d in u.decls)

    def block_sig(self, fn, where):
        ret = self.xc(fn.type, where + " (block result)")
        if not isinstance(ret, str): self.note("%s: a block whose result xc cannot pass" % where); return None
        ps = []
        for p in (fn.args.params if fn.args else []):
            if isinstance(p, c_ast.EllipsisParam): self.note("%s: a variadic block" % where); return None
            t = self.xc(p.type, where + " (block parameter)")
            if t == "void": continue
            if not isinstance(t, str):
                self.note("%s: a block taking a block or a struct" % where); return None
            ps.append(t)
        return "%s(%s)" % (ret, ", ".join(ps) or "void")

    # ── declarations ───────────────────────────────────────────────────────
    def pname(self, name, i):
        if not name or name in XC_RESERVED or name.startswith("__"): return "a%d" % i
        return name

    def function(self, d, fn):
        name = d.name
        where = name
        ret = self.xc(fn.type, where + " result")
        if not isinstance(ret, str):
            self.note("%s left out: its result has no xc form" % name); return
        parts = []; va = False
        for i, p in enumerate(fn.args.params if fn.args else []):
            if isinstance(p, c_ast.EllipsisParam): va = True; continue
            t = self.xc(p.type if isinstance(p, (c_ast.Decl, c_ast.Typename)) else p, "%s parameter %d" % (name, i + 1))
            if t == "void": continue
            if t is None:
                self.note("%s left out: parameter %d has no xc form" % (name, i + 1)); return
            pn = self.pname(getattr(p, "name", None), i)
            if isinstance(t, tuple):
                self.uses_cblock = True
                sig = t[1]
                r = sig[:sig.index("(")]
                parts.append("cblock %s %s%s" % (pn, r, sig[len(r):]))
            else:
                parts.append("%s %s" % (t, pn))
        if va: parts.append("...")
        self.lines.append("%s %s(%s);" % (ret, name, ", ".join(parts) or "void"))

    def run(self, ast):
        for d in ast.ext:
            f = getattr(getattr(d, "coord", None), "file", "") or ""
            mine = _under(f, self.from_dirs)
            if isinstance(d, c_ast.Typedef):
                self.typedefs[d.name] = d.type
                u = getattr(d.type, "type", None)
                if isinstance(u, c_ast.Union) and u.decls is not None and u.name: self.unions[u.name] = u
                continue
            if not isinstance(d, c_ast.Decl):
                continue
            t = d.type
            if isinstance(t, c_ast.TypeDecl) and isinstance(t.type, c_ast.Enum) and t.type.values is not None:
                self.enum(t.type, mine)
                if d.name is None: continue
            if isinstance(t, (c_ast.Enum,)) and t.values is not None:
                self.enum(t, mine); continue
            if not mine or d.name is None or d.name in self.seen:
                continue
            if "static" in (d.storage or []):
                continue
            if d.name in XC_RESERVED:
                self.note("%s left out: its name is an xc keyword" % d.name); continue
            self.seen.add(d.name)
            if isinstance(t, c_ast.FuncDecl):
                self.function(d, t)
            elif "extern" in (d.storage or []):
                rt = self.resolve(t)
                if isinstance(rt, c_ast.TypeDecl) and isinstance(rt.type, (c_ast.Struct, c_ast.Union)):
                    x = "u8"             # an object programs take the address of
                else:
                    x = self.xc(t, d.name)
                if not isinstance(x, str):
                    self.note("%s left out: an object with no xc type" % d.name); continue
                self.externs.add(d.name)
                self.lines.append("extern %s %s;" % (x, d.name))

    def enum(self, e, mine):
        v = 0
        for en in e.values.enumerators:
            if en.value is not None:
                cv = const_eval(en.value, self.consts)
                if cv is None: self.note("enumerator %s: a value c2xc cannot fold" % en.name); return
                v = cv
            if mine: self.consts[en.name] = v
            else: self.consts.setdefault("$" + en.name, v)
            v += 1


def const_eval(e, consts):
    if isinstance(e, c_ast.Constant):
        s = e.value.lower().rstrip("ul")
        try: return int(s, 0) if not s.startswith("0") or s.startswith("0x") or s == "0" else int(s, 8)
        except ValueError: return None
    if isinstance(e, c_ast.ID):
        return consts.get(e.name, consts.get("$" + e.name))
    if isinstance(e, c_ast.UnaryOp):
        a = const_eval(e.expr, consts)
        if a is None: return None
        v = {"-": -a, "~": ~a, "+": a, "!": int(not a)}.get(e.op)
        # ~1ull is unsigned: the u64 just below the largest, not -2
        if v is not None and v < 0 and isinstance(e.expr, c_ast.Constant):
            suf = re.search(r"[uUlL]+$", e.expr.value)
            if suf and "u" in suf.group(0).lower():
                v &= (1 << (64 if "l" in suf.group(0).lower() else 32)) - 1
        return v
    if isinstance(e, c_ast.BinaryOp):
        a = const_eval(e.left, consts); b = const_eval(e.right, consts)
        if a is None or b is None: return None
        ops = {"+": a + b, "-": a - b, "*": a * b, "<<": a << b if b < 128 else None, ">>": a >> b,
               "|": a | b, "&": a & b, "^": a ^ b}
        return ops.get(e.op)
    if isinstance(e, c_ast.Cast):
        v = const_eval(e.expr, consts)
        if v is None: return None
        names = getattr(getattr(e.to_type.type, "type", None), "names", None)
        if names and "unsigned" in names:
            bits = 64 if "long" in names else 32
            return v & ((1 << bits) - 1)
        return v
    return None


def macro_constants(text, from_dirs, consts, externs, parser):
    """`#define NAME value` lines from files under from_dirs (the -dD output,
    whose line markers say where each came from)."""
    out = []; cur = ""
    addr_of = {}         # function-like macro -> the argument it takes the address of (XPC_GLOBAL_OBJECT, DISPATCH_GLOBAL_OBJECT)
    for ln in text.split("\n"):
        m = re.match(r'#\s+\d+\s+"([^"]*)"', ln)
        if m: cur = m.group(1); continue
        m = re.match(r"#define\s+([A-Za-z_]\w*)\(([\w\s,]*)\)\s+(.+)$", ln)
        if m:
            params = [q.strip() for q in m.group(2).split(",")]
            g = re.search(r"&\s*\(?\s*(\w+)\s*\)?", m.group(3))
            if g and g.group(1) in params: addr_of[m.group(1)] = params.index(g.group(1))
            continue
        m = re.match(r"#define\s+([A-Za-z_]\w*)\s+(.+)$", ln)
        if not m or not _under(cur, from_dirs): continue
        name, body = m.group(1), m.group(2).strip()
        if name.startswith("_") or name in consts or name in XC_RESERVED: continue
        a = re.fullmatch(r"\(?\s*&\s*([A-Za-z_]\w*)\s*\)?", body)
        if not a:
            g = re.fullmatch(r"([A-Za-z_]\w*)\s*\(([^()]*)\)", body)
            if g and g.group(1) in addr_of:
                args = [q.strip() for q in g.group(2).split(",")]
                k = addr_of[g.group(1)]
                if k < len(args): a = re.match(r"(.*)", args[k])
        if a and a.group(1) in externs:
            out.append("#define %s ((pointer)&%s)" % (name, a.group(1))); continue
        expr = re.sub(r"\b(\d+|0x[0-9a-fA-F]+)[uUlL]+\b", r"\1", body)
        if not re.fullmatch(r"[\s\w()<>|&~+\-*^]+", expr): continue
        try: ast = parser.parse("int __c2xc_v = %s;" % expr, filename="<macro>")
        except Exception: continue
        v = const_eval(ast.ext[0].init, consts)
        if v is None: continue
        # an unsigned constant stays unsigned: ~0ull is the largest u64, not -1
        u = re.search(r"\b(\d+|0x[0-9a-fA-F]+)([uU][lL]*|[lL]*[uU])", body)
        if u and v < 0:
            v &= (1 << (64 if "l" in u.group(2).lower() else 32)) - 1
        consts[name] = v
    return out


def convert(header, from_dirs, sysroot, defs, out):
    if not from_dirs: from_dirs = [os.path.dirname(os.path.abspath(header))]
    src = clean(preprocess(header, sysroot, defs))
    parser = c_parser.CParser()
    try: ast = parser.parse(src, filename=header)
    except Exception as e:
        open(out + ".i", "w").write(src)
        sys.exit("c2xc --header: parse failed on %s: %s (cleaned text in %s.i)" % (header, e, out))
    h = Header(from_dirs)
    h.run(ast)
    macros = macro_constants(preprocess(header, sysroot, defs, macros=True), from_dirs, h.consts, h.externs, c_parser.CParser())
    w = []
    w.append("// Generated by c2xc --header from %s; do not edit." % os.path.basename(header))
    w.append("// Declarations only: the library's functions, constants and objects in xc spelling.")
    if h.uses_cblock: w.append('#import "CBlock.xc"')
    w.append("")
    for k, v in h.consts.items():
        if k.startswith("$"): continue
        w.append("#define %s %s" % (k, ("$%X" % v) if v > 0xFFFF else ("(%d)" % v if v < 0 else str(v))))
    w += macros
    w.append("")
    w += h.lines
    open(out, "w").write("\n".join(w) + "\n")
    return h.notes
