// XcTree.xc — libXcParser's view of the parser's nodes (#1728). In a
// directory of its own, built with --private, so no public signature of the
// library names the parser's Node.
//
// Also part of libXcParser: GPLv3 with the GCC Runtime Library Exception,
// version 3.1 (compiler/support/COPYING.RUNTIME). See LICENSING.md.
#import "Foundation.xc"
#import <Node>
#import "NodeDefs.xc"
#import <FloatEncoding>

class XcTree
    {
    static Node* of(Object* o) { return (Node*)o; }

    // A float literal as JSON: its decimal spelling without an f/d suffix
    // (exact, and a JSON number), or, spelled otherwise, a JSON string.
    static String* realText(String* t)
        {
        if (t == (String*)0) return String.withCString("0");
        u32 n = t.byteLength();
        while (n > (u32)0)
            {
            u8 c = t.byteAt(n - (u32)1);
            if (c != (u8)'f' && c != (u8)'F' && c != (u8)'d' && c != (u8)'D') break;
            n = n - (u32)1;
            }
        String* d = t.substringBytes((u32)0, n);
        // JSON: -?digits[.digits][(e|E)[+-]digits]
        u32 i = (u32)0;
        bool ok = n > (u32)0;
        u32 digits = (u32)0;
        while (i < n && d.byteAt(i) >= (u8)'0' && d.byteAt(i) <= (u8)'9') { i = i + (u32)1; digits = digits + (u32)1; }
        ok = ok && digits > (u32)0 && !(digits > (u32)1 && d.byteAt((u32)0) == (u8)'0');
        if (ok && i < n && d.byteAt(i) == (u8)'.')
            {
            i = i + (u32)1;
            u32 f = (u32)0;
            while (i < n && d.byteAt(i) >= (u8)'0' && d.byteAt(i) <= (u8)'9') { i = i + (u32)1; f = f + (u32)1; }
            ok = f > (u32)0;
            }
        if (ok && i < n && (d.byteAt(i) == (u8)'e' || d.byteAt(i) == (u8)'E'))
            {
            i = i + (u32)1;
            if (i < n && (d.byteAt(i) == (u8)'+' || d.byteAt(i) == (u8)'-')) i = i + (u32)1;
            u32 e = (u32)0;
            while (i < n && d.byteAt(i) >= (u8)'0' && d.byteAt(i) <= (u8)'9') { i = i + (u32)1; e = e + (u32)1; }
            ok = e > (u32)0;
            }
        if (ok && i == n) return d;
        String* q = String.withCString("\"");
        q.append(d);
        q.appendCString("\"");
        return q;
        }

    // A float literal's value, from the lexer's text of it.
    static f64 real(String* text)
        {
        if (text == (String*)0)
            return (f64)0;
        Data* b = FloatEncoding.ieeeBytes(text, true);
        if (b == (Data*)0 || b.length() < (u32)8)
            return (f64)0;
        u64 bits = (u64)0;
        for (u32 i = (u32)0; i < (u32)8; i = i + (u32)1)
            bits = bits | ((u64)b.byteAt(i) << ((u64)8 * (u64)i));
        f64 v = (f64)0;
        memcpy((pointer)&v, (pointer)&bits, (u64)8);
        return v;
        }

    // The statement containers: a block inside one is a block; anywhere else
    // (an initialiser, an argument) a brace list is an array literal.
    static bool holdsStatements(u16 k)
        {
        return k == (u16)nkProgram || k == (u16)nkFunctionDecl || k == (u16)nkMethodDecl || k == (u16)nkBlock
            || k == (u16)nkIf || k == (u16)nkWhile || k == (u16)nkForCStyle || k == (u16)nkForIn
            || k == (u16)nkSwitch || k == (u16)nkCase || k == (u16)nkTry || k == (u16)nkCatch
            || k == (u16)nkDefer || k == (u16)nkPar || k == (u16)nkParReduce || k == (u16)nkClassDecl
            || k == (u16)nkMarkerInit || k == (u16)nkMarkerCond || k == (u16)nkMarkerStep || k == (u16)$FFFF;
        }

    static String* kindName(Object* o, u16 parentKind)
        {
        Node* n = (Node*)o;
        u16 k = n.kind();
        string s = "other";
        if (k == (u16)nkProgram) s = "program";
        else if (k == (u16)nkFunctionDecl) s = "function";
        else if (k == (u16)nkMethodDecl) s = "method";
        else if (k == (u16)nkVariableDecl) s = "variable";
        else if (k == (u16)nkStructDecl) s = "struct";
        else if (k == (u16)nkTypedefDecl) s = "typedef";
        else if (k == (u16)nkEnumDecl) s = "enum";
        else if (k == (u16)nkEnumMember) s = "enum-member";
        else if (k == (u16)nkClassDecl) s = "class";
        else if (k == (u16)nkProtocolDecl) s = "protocol";
        else if (k == (u16)nkUseDecl) s = "use";
        else if (k == (u16)nkParam) s = "parameter";
        else if (k == (u16)nkBlock) s = XcTree.holdsStatements(parentKind) ? "block" : "array";
        else if (k == (u16)nkIf) s = "if";
        else if (k == (u16)nkWhile) s = "while";
        else if (k == (u16)nkForCStyle) s = "for";
        else if (k == (u16)nkForIn) s = "for-in";
        else if (k == (u16)nkReturn) s = "return";
        else if (k == (u16)nkBreak) s = "break";
        else if (k == (u16)nkContinue) s = "continue";
        else if (k == (u16)nkGoto) s = "goto";
        else if (k == (u16)nkGotoLabel || k == (u16)nkLabel) s = "label";
        else if (k == (u16)nkSwitch) s = "switch";
        else if (k == (u16)nkCase) s = "case";
        else if (k == (u16)nkAsmBlock) s = "asm";
        else if (k == (u16)nkAsmLine) s = "asm-line";
        else if (k == (u16)nkExprStatement) s = "expression";
        else if (k == (u16)nkTupleAssign) s = "tuple-assign";
        else if (k == (u16)nkDelete) s = "delete";
        else if (k == (u16)nkDefer) s = "defer";
        else if (k == (u16)nkThrow) s = "throw";
        else if (k == (u16)nkTry) s = "try";
        else if (k == (u16)nkCatch) s = "catch";
        else if (k == (u16)nkPar) s = "par";
        else if (k == (u16)nkParReduce) s = "par-reduce";
        else if (k == (u16)nkBinary) s = "binary";
        else if (k == (u16)nkUnary) s = "unary";
        else if (k == (u16)nkPostfix) s = "postfix";
        else if (k == (u16)nkAssign) s = "assign";
        else if (k == (u16)nkCall) s = "call";
        else if (k == (u16)nkMethodCall) s = "method-call";
        else if (k == (u16)nkSubscript) s = "subscript";
        else if (k == (u16)nkSlice) s = "slice";
        else if (k == (u16)nkRange) s = "range";
        else if (k == (u16)nkMember) s = "member";
        else if (k == (u16)nkTernary) s = "ternary";
        else if (k == (u16)nkCast) s = "cast";
        else if (k == (u16)nkIdent) s = "identifier";
        else if (k == (u16)nkInt) s = n.nilLit() ? "nil" : "int";
        else if (k == (u16)nkFloat) s = "float";
        else if (k == (u16)nkStr) s = "string";
        else if (k == (u16)nkChar) s = "char";
        else if (k == (u16)nkBool) s = "bool";
        else if (k == (u16)nkNew) s = "new";
        else if (k == (u16)nkSizeof) s = "sizeof";
        return String.withCString(s);
        }

    }
