// client.xc — xcparser.sh's client of libXcParser: a Token and a Node of its
// own beside the library's private ones, a tree with every slot, tokens,
// diagnostics, and the preprocessor with and without an import resolver.
// Its output is client.expected on every target.
#import "Stdio.xc"
#import <XcParser>
// A client's own Token and Node, beside the library's private ones.
class Token { u32 v; void init(void) { v = (u32)7; } }
class Node { u32 w; void init(void) { w = (u32)9; } }

class Res <XcImportResolver>
    {
    u8 u;
    String* sourceFor(String* importName, String* fromFile)
        {
        if (importName.equals(String.withCString("Two.xc")))
            return String.withCString("#define TWO 2\ni32 two(void) { return TWO; }\n");
        return (String*)0;
        }
    }

class Show
    {
    static void line(XcNode* n, u32 depth, string label)
        {
        if (n == (XcNode*)0) return;
        String* s = new String();
        for (u32 i = (u32)0; i < depth; i = i + (u32)1) s.appendCString("  ");
        if (label != (string)0) { s.appendCString(label); s.appendCString(": "); }
        s.append(n.kind());
        if (n.name() != (String*)0) { s.appendCString(" name="); s.append(n.name()); }
        if (n.op() != (String*)0) { s.appendCString(" op="); s.append(n.op()); }
        if (n.type() != (String*)0) { s.appendCString(" type="); s.append(n.type()); }
        if (n.text() != (String*)0) { s.appendCString(" text="); s.append(n.text()); }
        if (n.kind().equals(String.withCString("int"))) s.appendFormat(" %ld", (i32)n.number());
        if (n.kind().equals(String.withCString("float"))) s.appendFormat(" %g", n.real());
        s.appendFormat(" @%lu:%lu", n.line(), n.column());
        Stdio.printf("%s\n", s.cString());
        string[13] slots = {"cond", "then", "else", "init", "step", "body", "value", "left", "right", "target", "operand", "receiver", "index"};
        for (u32 i = (u32)0; i < (u32)13; i = i + (u32)1)
            Show.line(n.slot(String.withCString(slots[i])), depth + (u32)1, slots[i]);
        Array* k = n.children();
        for (u32 i = (u32)0; i < k.count(); i = i + (u32)1)
            Show.line((XcNode*)k.get(i), depth + (u32)1, (string)0);
        }
    static void diags(Array* d)
        {
        for (u32 i = (u32)0; i < d.count(); i = i + (u32)1)
            {
            XcDiagnostic* x = (XcDiagnostic*)d.get(i);
            Stdio.printf("  %s %lu:%lu %s\n", x.isError() ? "error" : "warning", x.line(), x.column(), x.message().cString());
            }
        }
    }

i32 main(void)
{
    Token* t = new Token(); t.init();
    Node* m = new Node(); m.init();
    Stdio.printf("own %lu %lu\n", t.v, m.w);
    String* src = String.withCString("i32 f(i32 a, f64 b)\n{\n    i32 x[2] = {1, 2};\n    if (a > 1) { a += 2; } else a--;\n    for (i32 i = 0; i < 2; i++) a = a + x[i];\n    String* s = String.withCString(\"hi\");\n    s = nil;\n    return b > 1.5 ? -a : f(a, b);\n}\n");
    XcParse* p = XcParser.parse(src, String.withCString("t.xc"));
    Stdio.printf("ok=%d\n", p.ok() ? 1 : 0);
    Show.line(p.root(), (u32)0, (string)0);
    Array* toks = XcParser.tokenize(String.withCString("x = 3 + 4.5;"), String.withCString("k.xc"));
    for (u32 i = (u32)0; i < toks.count(); i = i + (u32)1)
        {
        XcToken* k = (XcToken*)toks.get(i);
        Stdio.printf("tok %s '%s' @%lu:%lu\n", k.kind().cString(), k.text() != (String*)0 ? k.text().cString() : "", k.line(), k.column());
        }
    XcParse* bad = XcParser.parse(String.withCString("i32 g(void) { return 1 + ; }\n"), String.withCString("bad.xc"));
    Stdio.printf("bad ok=%d\n", bad.ok() ? 1 : 0);
    Show.diags(bad.diagnostics());
    Map* defs = new Map();
    defs.set((Hashable*)String.withCString("N"), (Object*)String.withCString("4"));
    XcPreprocessed* pp = XcParser.preprocess(String.withCString("#if N > 3\ni32 big = N;\n#endif\n#import \"Two.xc\"\n"), String.withCString("p.xc"), defs);
    Stdio.printf("pp ok=%d\n", pp.ok() ? 1 : 0);
    Show.diags(pp.diagnostics());
    Res* r = new Res();
    XcPreprocessed* pw = XcParser.preprocessWith(String.withCString("#import \"Two.xc\"\ni32 z = TWO;\n"), String.withCString("p.xc"), defs, (XcImportResolver*)r);
    Stdio.printf("pw ok=%d text:\n%s", pw.ok() ? 1 : 0, pw.text().cString());
    Show.diags(pw.diagnostics());
    return 0;
}
