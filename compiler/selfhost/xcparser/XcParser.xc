// XcParser.xc — libXcParser: xcc's own lexer, parser and preprocessor as a
// library, for tools written in xc (an interpreter, a formatter, a linter, an
// editor's outline). #1728.
// =================================================================
//
// Built with `--emit-lib --private` on the front end's source directories, so
// a client sees only the classes below: the parser's own Node, Token, Lexer,
// Parser and Preprocessor stay private (a client may have classes of those
// names), and every field here that holds one is an Object*.
//
// No file or network access: the caller supplies the text. An #import inside
// preprocessWith asks the caller's XcImportResolver for its text; inside
// preprocess it is an error. No state is kept between calls.
//
// Stability: within a major xcc version the kind, slot
// and flag names keep their meaning, and new ones may only be added. A tool
// treats a kind it does not know as `other`.
//
// Also part of libXcParser: GPLv3 with the GCC Runtime Library Exception,
// version 3.1 (compiler/support/COPYING.RUNTIME). See LICENSING.md.
#import "Foundation.xc"
#import <TokenType>
#import "TokenTypeDefs.xc"
#import <Token>
#import <Lexer>
#import <Node>
#import "NodeDefs.xc"
#import <Parser>
#import <Preprocessor>
#import <XcTree>

// One message: its text, where it is (1-based), and whether it is an error.
class XcDiagnostic
    {
    String* _message;
    u32 _line;
    u32 _column;
    bool _error;

    String* message(void) { return _message; }
    u32 line(void) { return _line; }
    u32 column(void) { return _column; }
    bool isError(void) { return _error; }

    // From the front end's form, "file:line:col: error: text" or, for a
    // warning, "category<TAB>file:line:col: warning: text".
    static XcDiagnostic* fromText(String* t)
        {
        XcDiagnostic* d = new XcDiagnostic();
        String* s = t;
        u32 tab = s.byteIndexOf(String.withCString("\t"));
        if (tab != String.notFound())
            s = s.substringFromByte(tab + (u32)1);
        d._error = true;
        u32 at = s.byteIndexOf(String.withCString(": error: "));
        u32 skip = (u32)9;
        if (at == String.notFound())
            {
            at = s.byteIndexOf(String.withCString(": warning: "));
            skip = (u32)11;
            d._error = at == String.notFound();
            }
        if (at == String.notFound())
            {
            d._message = s;
            return d;
            }
        d._message = s.substringFromByte(at + skip);
        // file:line:col, or file:line: the numbers after the last colons.
        String* where = s.substringBytes((u32)0, at);
        Array* parts = where.splitOnByte((u8)':');
        u32 n = parts.count();
        if (n >= (u32)3)
            {
            d._line = XcDiagnostic.number((String*)parts.get(n - (u32)2));
            d._column = XcDiagnostic.number((String*)parts.get(n - (u32)1));
            if (d._line == (u32)0)
                {
                d._line = d._column;
                d._column = (u32)0;
                }
            }
        else if (n == (u32)2)
            d._line = XcDiagnostic.number((String*)parts.get((u32)1));
        return d;
        }
    static u32 number(String* s)
        {
        u32 v = (u32)0;
        for (u32 i = (u32)0; i < s.byteLength(); i = i + (u32)1)
            {
            u8 c = s.byteAt(i);
            if (c < (u8)'0' || c > (u8)'9')
                return (u32)0;
            v = v * (u32)10 + (u32)(c - (u8)'0');
            }
        return v;
        }
    }

// One token of the lexer.
class XcToken
    {
    String* _kind;
    String* _text;
    i64 _number;
    f64 _real;
    u32 _line;
    u32 _column;

    String* kind(void) { return _kind; }
    String* text(void) { return _text; }
    i64 number(void) { return _number; }
    f64 real(void) { return _real; }
    u32 line(void) { return _line; }
    u32 column(void) { return _column; }
    }

// One node of the tree.
class XcNode
    {
    // The methods named with a leading underscore are the library's own, not
    // part of its API (#943's `internal` will say so in the language).
    Object* _n;          // the parser's node (private to the library)
    String* _kind;       // its stable kind name
    bool _clause;        // a C-style loop's clause: its own position

    // The node `n` as a child of a node of internal kind `parentKind`.
    static XcNode* _wrap(Object* n, u16 parentKind)
        {
        if (n == (Object*)0)
            return (XcNode*)0;
        XcNode* x = new XcNode();
        x._n = n;
        x._kind = XcTree.kindName(n, parentKind);
        return x;
        }


    String* kind(void) { return _kind; }
    // Where it starts: a statement's first token, an expression's operator
    // or first token, a declaration's name.
    u32 line(void)
        {
        u32 l = _clause ? (u32)0 : XcTree.of(_n).stmtLine();
        return l != (u32)0 ? l : XcTree.of(_n).line();
        }
    u32 column(void)
        {
        return !_clause && XcTree.of(_n).stmtLine() != (u32)0 ? XcTree.of(_n).stmtCol() : XcTree.of(_n).col();
        }

    // The file it came from: the name given to parse, or the file an
    // `#line` (as preprocess writes for an import) names.
    String* file(void) { return XcTree.of(_n).file(); }

    // Identifiers, member, callee and declared names; 0 if none.
    String* name(void)
        {
        u16 k = XcTree.of(_n).kind();
        if (k == (u16)nkStr || k == (u16)nkFloat || k == (u16)nkInt || k == (u16)nkChar || k == (u16)nkBool)
            return (String*)0;
        return XcTree.of(_n).name();
        }
    // An operator's spelling ("+", "+=", "!", "++"); 0 if none.
    String* op(void)
        {
        u16 k = XcTree.of(_n).kind();
        if (k == (u16)nkBinary || k == (u16)nkUnary || k == (u16)nkPostfix || k == (u16)nkAssign)
            return XcTree.of(_n).op();
        return (String*)0;
        }
    // A declaration's type as written ("i32", "String*"), or a function's or
    // method's result type; 0 if none.
    String* type(void)
        {
        u16 k = XcTree.of(_n).kind();
        if (k == (u16)nkVariableDecl || k == (u16)nkParam || k == (u16)nkFunctionDecl || k == (u16)nkMethodDecl
            || k == (u16)nkCast)
            return XcTree.of(_n).op();
        return (String*)0;
        }
    // A string literal's text (unescaped), or a char's; 0 if none.
    String* text(void)
        {
        u16 k = XcTree.of(_n).kind();
        if (k == (u16)nkStr)
            return XcTree.of(_n).name();
        if (k == (u16)nkChar)
            {
            String* c = new String();
            c.appendByte((u8)XcTree.of(_n).num());
            return c;
            }
        return (String*)0;
        }
    // An int literal's value, a char's code, a bool's 0 or 1.
    i64 number(void)
        {
        u16 k = XcTree.of(_n).kind();
        if (k == (u16)nkInt || k == (u16)nkChar || k == (u16)nkBool)
            return XcTree.of(_n).num();
        return (i64)0;
        }
    // A float literal's value.
    f64 real(void)
        {
        return XcTree.of(_n).kind() == (u16)nkFloat ? XcTree.real(XcTree.of(_n).name()) : (f64)0;
        }
    // A qualifier, by name: "static", "varargs", "throws", "extern",
    // "volatile", "global".
    bool flag(String* which)
        {
        u32 f = (u32)0;
        if (which.equals(String.withCString("static"))) f = (u32)NF_STATIC;
        else if (which.equals(String.withCString("varargs"))) f = (u32)NF_VARARGS;
        else if (which.equals(String.withCString("throws"))) f = (u32)NF_THROWS;
        else if (which.equals(String.withCString("extern"))) f = (u32)NF_EXTERN;
        else if (which.equals(String.withCString("volatile"))) f = (u32)NF_VOLATILE;
        else if (which.equals(String.withCString("global"))) f = (u32)NF_GLOBAL;
        return f != (u32)0 && XcTree.of(_n).hasFlag(f);
        }

    // Every slot name and flag name, in the order JSON lists them.
    static Array* slotNames(void)
        {
        Array* a = new Array();
        string[13] n = {"init", "cond", "step", "then", "else", "receiver", "target", "left", "operand", "index", "right", "value", "body"};
        for (u32 i = (u32)0; i < (u32)13; i = i + (u32)1)
            a.add((Object*)String.withCString(n[i]));
        return a;
        }
    static Array* flagNames(void)
        {
        Array* a = new Array();
        string[6] n = {"static", "varargs", "throws", "extern", "volatile", "global"};
        for (u32 i = (u32)0; i < (u32)6; i = i + (u32)1)
            a.add((Object*)String.withCString(n[i]));
        return a;
        }
    // This node and all below it as JSON.
    String* json(void)
        {
        String* out = new String();
        XcJson.node(out, self);
        return out;
        }
    // A float literal's text, for JSON.
    String* _lit(void) { return XcTree.of(_n).name(); }

    XcNode* _kid(u32 i)
        {
        return i < XcTree.of(_n).kidCount() ? XcNode._wrap((Object*)XcTree.of(_n).kid(i), XcTree.of(_n).kind()) : (XcNode*)0;
        }
    // A C-style loop's clause under its marker, unwrapped.
    XcNode* _marker(u16 mk)
        {
        for (u32 i = (u32)0; i < XcTree.of(_n).kidCount(); i = i + (u32)1)
            {
            Node* m = XcTree.of(_n).kid(i);
            if (m.kind() == mk)
                {
                XcNode* c = m.kidCount() > (u32)0 ? XcNode._wrap((Object*)m.kid((u32)0), (u16)$FFFF) : (XcNode*)0;
                if (c != (XcNode*)0)
                    c._clause = true;
                return c;
                }
            }
        return (XcNode*)0;
        }
    // The last child that is no marker: a loop's or a declaration's body.
    XcNode* _body(void)
        {
        for (u32 i = XcTree.of(_n).kidCount(); i > (u32)0; i = i - (u32)1)
            {
            Node* m = XcTree.of(_n).kid(i - (u32)1);
            u16 mk = m.kind();
            if (mk != (u16)nkMarkerInit && mk != (u16)nkMarkerCond && mk != (u16)nkMarkerStep && mk != (u16)nkParam)
                return XcNode._wrap((Object*)m, XcTree.of(_n).kind());
            }
        return (XcNode*)0;
        }

    // A fixed child, by name; 0 if this kind has no such slot or it is absent.
    XcNode* slot(String* which)
        {
        u16 k = XcTree.of(_n).kind();
        bool isW = which.equals(String.withCString("cond"));
        if (k == (u16)nkIf || k == (u16)nkTernary)
            {
            if (isW) return _kid((u32)0);
            if (which.equals(String.withCString("then"))) return _kid((u32)1);
            if (which.equals(String.withCString("else"))) return _kid((u32)2);
            return (XcNode*)0;
            }
        if (k == (u16)nkWhile)
            {
            if (isW) return _kid((u32)0);
            if (which.equals(String.withCString("body"))) return _kid((u32)1);
            return (XcNode*)0;
            }
        if (k == (u16)nkForCStyle)
            {
            if (which.equals(String.withCString("init"))) return _marker((u16)nkMarkerInit);
            if (isW) return _marker((u16)nkMarkerCond);
            if (which.equals(String.withCString("step"))) return _marker((u16)nkMarkerStep);
            if (which.equals(String.withCString("body"))) return _body();
            return (XcNode*)0;
            }
        if (k == (u16)nkFunctionDecl || k == (u16)nkMethodDecl)
            {
            if (which.equals(String.withCString("body")))
                {
                XcNode* b = _body();
                return b != (XcNode*)0 && b.kind().equals(String.withCString("block")) ? b : (XcNode*)0;
                }
            return (XcNode*)0;
            }
        if (k == (u16)nkReturn || k == (u16)nkExprStatement || k == (u16)nkThrow || k == (u16)nkCast)
            return which.equals(String.withCString("value")) ? _kid((u32)0) : (XcNode*)0;
        if (k == (u16)nkVariableDecl)
            return which.equals(String.withCString("init")) ? _kid((u32)0) : (XcNode*)0;
        if (k == (u16)nkBinary)
            {
            if (which.equals(String.withCString("left"))) return _kid((u32)0);
            if (which.equals(String.withCString("right"))) return _kid((u32)1);
            return (XcNode*)0;
            }
        if (k == (u16)nkAssign)
            {
            if (which.equals(String.withCString("target"))) return _kid((u32)0);
            if (which.equals(String.withCString("value"))) return _kid((u32)1);
            return (XcNode*)0;
            }
        if (k == (u16)nkUnary || k == (u16)nkPostfix)
            return which.equals(String.withCString("operand")) ? _kid((u32)0) : (XcNode*)0;
        if (k == (u16)nkMethodCall || k == (u16)nkMember)
            return which.equals(String.withCString("receiver")) ? _kid((u32)0) : (XcNode*)0;
        if (k == (u16)nkSubscript)
            {
            if (which.equals(String.withCString("receiver"))) return _kid((u32)0);
            if (which.equals(String.withCString("index"))) return _kid((u32)1);
            return (XcNode*)0;
            }
        return (XcNode*)0;
        }

    // The list: a block's statements, a call's arguments (a method call's
    // after its receiver), an array's elements, a function's parameters, a
    // class's members, the program's declarations. A kind with slots and no
    // list has none; a kind with neither lists all it holds.
    Array* children(void)
        {
        Array* out = new Array();
        Node* n = XcTree.of(_n);
        u16 k = n.kind();
        u32 from = (u32)0;
        bool params = k == (u16)nkFunctionDecl || k == (u16)nkMethodDecl;
        if (k == (u16)nkMethodCall)
            from = (u32)1;
        else if (k == (u16)nkIf || k == (u16)nkWhile || k == (u16)nkForCStyle || k == (u16)nkTernary
                 || k == (u16)nkReturn || k == (u16)nkExprStatement || k == (u16)nkThrow || k == (u16)nkCast
                 || k == (u16)nkVariableDecl || k == (u16)nkBinary || k == (u16)nkAssign || k == (u16)nkUnary
                 || k == (u16)nkPostfix || k == (u16)nkMember || k == (u16)nkSubscript)
            return out;
        for (u32 i = from; i < n.kidCount(); i = i + (u32)1)
            {
            Node* c = n.kid(i);
            if (params && c.kind() != (u16)nkParam)
                continue;
            out.add((Object*)XcNode._wrap((Object*)c, k));
            }
        return out;
        }
    }

// JSON, the form `xcc --emit-ast` writes.
class XcJson
    {
    static void str(String* out, String* v)
        {
        out.appendByte((u8)34);
        for (u32 i = (u32)0; i < v.byteLength(); i = i + (u32)1)
            {
            u8 c = v.byteAt(i);
            if (c == (u8)34 || c == (u8)92) { out.appendByte((u8)92); out.appendByte(c); }
            else if (c == (u8)10) out.appendCString("\\n");
            else if (c == (u8)13) out.appendCString("\\r");
            else if (c == (u8)9) out.appendCString("\\t");
            else if (c < (u8)32) out.appendFormat("\\u%04lx", (u32)c);
            else out.appendByte(c);
            }
        out.appendByte((u8)34);
        }
    // Whether `v` is well-formed UTF-8.
    static bool utf8(String* v)
        {
        u32 n = v.byteLength();
        u32 i = (u32)0;
        while (i < n)
            {
            u8 c = v.byteAt(i);
            u32 more = (u32)0;
            if (c < (u8)$80) more = (u32)0;
            else if (c >= (u8)$C2 && c <= (u8)$DF) more = (u32)1;
            else if (c >= (u8)$E0 && c <= (u8)$EF) more = (u32)2;
            else if (c >= (u8)$F0 && c <= (u8)$F4) more = (u32)3;
            else return false;
            if (more > (u32)0 && i + more >= n) return false;   // cut short
            for (u32 k = (u32)1; k <= more; k = k + (u32)1)
                if ((v.byteAt(i + k) & (u8)$C0) != (u8)$80)
                    return false;
            i = i + (u32)1 + more;
            }
        return true;
        }
    static void field(String* out, string key, String* v)
        {
        if (v == (String*)0) return;
        out.appendCString(",\"");
        out.appendCString(key);
        out.appendCString("\":");
        XcJson.str(out, v);
        }
    static void node(String* out, XcNode* n)
        {
        out.appendCString("{\"kind\":");
        XcJson.str(out, n.kind());
        out.appendFormat(",\"line\":%lu,\"column\":%lu", n.line(), n.column());
        XcJson.field(out, "name", n.name());
        XcJson.field(out, "op", n.op());
        XcJson.field(out, "type", n.type());
        String* tx = n.text();
        if (tx != (String*)0 && !XcJson.utf8(tx))
            {
            // Not UTF-8 (a "\xe9" escape): the bytes, in hex, so the JSON
            // stays valid and loses nothing.
            String* h = new String();
            for (u32 i = (u32)0; i < tx.byteLength(); i = i + (u32)1)
                h.appendFormat("%02lx", (u32)tx.byteAt(i));
            XcJson.field(out, "bytes", h);
            }
        else
            XcJson.field(out, "text", tx);
        String* k = n.kind();
        if (k.equals(String.withCString("int")) || k.equals(String.withCString("char")) || k.equals(String.withCString("bool")))
            out.appendFormat(",\"value\":%s", String.withI64(n.number()).cString());
        if (k.equals(String.withCString("float")))
            out.appendFormat(",\"value\":%s", XcTree.realText(n._lit()).cString());
        Array* fl = XcNode.flagNames();
        bool any = false;
        for (u32 i = (u32)0; i < fl.count(); i = i + (u32)1)
            if (n.flag((String*)fl.get(i)))
                {
                out.appendCString(any ? "," : ",\"flags\":[");
                XcJson.str(out, (String*)fl.get(i));
                any = true;
                }
        if (any) out.appendCString("]");
        Array* sl = XcNode.slotNames();
        any = false;
        for (u32 i = (u32)0; i < sl.count(); i = i + (u32)1)
            {
            XcNode* c = n.slot((String*)sl.get(i));
            if (c == (XcNode*)0) continue;
            out.appendCString(any ? "," : ",\"slots\":{");
            XcJson.str(out, (String*)sl.get(i));
            out.appendCString(":");
            XcJson.node(out, c);
            any = true;
            }
        if (any) out.appendCString("}");
        Array* kids = n.children();
        if (kids.count() > (u32)0)
            {
            out.appendCString(",\"children\":[");
            for (u32 i = (u32)0; i < kids.count(); i = i + (u32)1)
                {
                if (i > (u32)0) out.appendCString(",");
                XcJson.node(out, (XcNode*)kids.get(i));
                }
            out.appendCString("]");
            }
        out.appendCString("}");
        }
    }

// A parse: the tree, and what the lexer and parser said.
class XcParse
    {
    XcNode* _root;
    Array* _diagnostics;

    XcNode* root(void) { return _root; }
    Array* diagnostics(void) { return _diagnostics; }

    // A parse from the parser's root and its messages (the compiler's
    // --emit-ast; not part of the API).
    static XcParse* _from(Object* root, Array* texts)
        {
        XcParse* p = new XcParse();
        p._diagnostics = new Array();
        XcParser.addAll(p._diagnostics, texts);
        p._root = XcNode._wrap(root, (u16)$FFFF);
        return p;
        }

    // The tree as JSON: {"kind":"program",…,"children":[…]}, keeping only
    // the declarations from `file` (all of them when 0), and the
    // diagnostics: {"ast":…,"diagnostics":[{"line","column","error","message"}]}.
    String* json(String* file)
        {
        String* out = String.withCString("{\"ast\":");
        XcNode* r = _root;
        out.appendCString("{\"kind\":\"program\",\"line\":1,\"column\":1,\"children\":[");
        Array* kids = r.children();
        bool first = true;
        for (u32 i = (u32)0; i < kids.count(); i = i + (u32)1)
            {
            XcNode* c = (XcNode*)kids.get(i);
            if (file != (String*)0 && (c.file() == (String*)0 || !c.file().equals(file)))
                continue;
            if (!first) out.appendCString(",");
            XcJson.node(out, c);
            first = false;
            }
        out.appendCString("]},\"diagnostics\":[");
        for (u32 i = (u32)0; i < _diagnostics.count(); i = i + (u32)1)
            {
            XcDiagnostic* d = (XcDiagnostic*)_diagnostics.get(i);
            if (i > (u32)0) out.appendCString(",");
            out.appendFormat("{\"line\":%lu,\"column\":%lu,\"error\":%s,\"message\":", d.line(), d.column(), d.isError() ? "true" : "false");
            XcJson.str(out, d.message());
            out.appendCString("}");
            }
        out.appendCString("]}\n");
        return out;
        }
    bool ok(void)
        {
        for (u32 i = (u32)0; i < _diagnostics.count(); i = i + (u32)1)
            if (((XcDiagnostic*)_diagnostics.get(i)).isError())
                return false;
        return true;
        }
    }

// Preprocessed text, ready for XcParser.parse, and what the preprocessor said.
class XcPreprocessed
    {
    String* _text;
    Array* _diagnostics;

    String* text(void) { return _text; }
    Array* diagnostics(void) { return _diagnostics; }
    bool ok(void)
        {
        for (u32 i = (u32)0; i < _diagnostics.count(); i = i + (u32)1)
            if (((XcDiagnostic*)_diagnostics.get(i)).isError())
                return false;
        return true;
        }
    }

// Where an #import's text comes from, when the caller allows imports.
protocol XcImportResolver
    {
    // The text of the file `importName` names, imported from `fromFile`; 0
    // when there is none (an error at the import).
    String* sourceFor(String* importName, String* fromFile);
    }

// The resolver as the preprocessor calls it.
class XcResolverCall
    {
    Object* _r;
    String* resolve(String* name, String* from)
        {
        return ((XcImportResolver*)_r).sourceFor(name, from);
        }
    }

// The entry point.
class XcParser
    {
    static void addAll(Array* out, Array* texts)
        {
        for (u32 i = (u32)0; texts != (Array*)0 && i < texts.count(); i = i + (u32)1)
            out.add((Object*)XcDiagnostic.fromText((String*)texts.get(i)));
        }

    // The tokens of `text`, the end-of-file token left out.
    static Array* tokenize(String* text, String* fileName)
        {
        Array* out = new Array();
        Lexer* lex = Lexer.with(text, fileName);
        Array* toks = lex.tokenise();
        for (u32 i = (u32)0; i < toks.count(); i = i + (u32)1)
            {
            Token* t = (Token*)toks.get(i);
            if (t.isEOF())
                break;
            XcToken* x = new XcToken();
            u16 ty = t.type();
            if (ty == (u16)tokIntLiteral) x._kind = String.withCString("int");
            else if (ty == (u16)tokFloatLiteral) x._kind = String.withCString("float");
            else if (ty == (u16)tokCharLiteral) x._kind = String.withCString("char");
            else if (ty == (u16)tokStringLiteral) x._kind = String.withCString("string");
            else if (ty == (u16)tokIdentifier) x._kind = String.withCString("identifier");
            else x._kind = String.withCString(TokenNames.of(ty));
            x._text = t.value();
            x._number = t.intValue();
            x._real = ty == (u16)tokFloatLiteral ? XcTree.real(t.value()) : (f64)0;
            x._line = t.line();
            x._column = t.col();
            out.add((Object*)x);
            }
        return out;
        }

    // The tree of `text`, with no preprocessing: a `#` line is a diagnostic.
    // The root is a `program` even when there are errors. A type the text
    // neither declares nor imports reads as a value (`T* p = q` is then a
    // product): preprocess with a resolver first, or name it in parseWithTypes.
    static XcParse* parse(String* text, String* fileName)
        {
        return XcParser.parseWithTypes(text, fileName, (Array*)0);
        }

    // …knowing `typeNames` (Strings) as types, as if declared by an import.
    static XcParse* parseWithTypes(String* text, String* fileName, Array* typeNames)
        {
        XcParse* p = new XcParse();
        p._diagnostics = new Array();
        Lexer* lex = Lexer.with(text, fileName);
        Array* toks = lex.tokenise();
        XcParser.addAll(p._diagnostics, lex.diagnostics());
        Parser* parser = Parser.with(toks);
        parser.addTypeName(String.withCString("Object"));
        parser.addTypeName(String.withCString("String"));
        // The par and cblock runtimes' classes, so those forms parse without
        // their imports (whether they are imported is for the compiler).
        parser.addTypeName(String.withCString("ParChunk"));
        parser.addTypeName(String.withCString("CBlock"));
        for (u32 i = (u32)0; typeNames != (Array*)0 && i < typeNames.count(); i = i + (u32)1)
            parser.addTypeName((String*)typeNames.get(i));
        Node* root = parser.parse();
        XcParser.addAll(p._diagnostics, parser.errors());
        XcParser.addAll(p._diagnostics, parser.warnings());
        if (root == (Node*)0)
            root = new Node();
        p._root = XcNode._wrap((Object*)root, (u16)$FFFF);
        return p;
        }

    // `text` preprocessed (#define, #if, macros), with `defines` (name ->
    // value, as -D gives them) defined first. An #import is an error here.
    static XcPreprocessed* preprocess(String* text, String* fileName, Map* defines)
        {
        return XcParser.run(text, fileName, defines, (XcResolverCall*)0);
        }

    // …and an #import takes its text from `resolver`.
    static XcPreprocessed* preprocessWith(String* text, String* fileName, Map* defines, XcImportResolver* resolver)
        {
        XcResolverCall* rc = new XcResolverCall();
        rc._r = (Object*)resolver;
        return XcParser.run(text, fileName, defines, rc);
        }

    static XcPreprocessed* run(String* text, String* fileName, Map* defines, XcResolverCall* rc)
        {
        Preprocessor* pp = new Preprocessor();
        if (rc != (XcResolverCall*)0)
            {
            callback cb String*(String* name, String* from) = &rc.resolve;
            pp.setSandboxed(cb);
            }
        else
            pp.setSandboxed((callback String*(String* name, String* from))0);
        Array* names = defines == (Map*)0 ? new Array() : defines.allKeys();
        names.sort();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            pp.define((String*)names.get(i), (String*)defines.get((Hashable*)names.get(i)));
        XcPreprocessed* r = new XcPreprocessed();
        r._diagnostics = new Array();
        String* out = pp.preprocessSource(text, fileName);
        r._text = out != (String*)0 ? out : String.withCString("");
        XcParser.addAll(r._diagnostics, pp.errors());
        XcParser.addAll(r._diagnostics, pp.warnings());
        return r;
        }
    }
