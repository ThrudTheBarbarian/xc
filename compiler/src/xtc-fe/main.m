#import <Foundation/Foundation.h>
#import "XTCommandLineOptions.h"
#import "XTCompilerDriver.h"
#import "XTIRModule.h"
#import "XTIRPrinter.h"
#import "XTInterfaceSerializer.h"
#import "XTLexer.h"
#import "XTToken.h"
#import "XTDiagnosticEngine.h"
#import "XTPreprocessor.h"
#import "XTParser.h"
#import "XTTypeTable.h"
#import "XTASTDumper.h"
#import "XTSemanticAnalyzer.h"
#import "XTSemanticAnalyzer+Analysis.h"
#import "XTPointerType.h"
#import "XTStructType.h"
#import "XTType.h"
#import "XTDeclNodes.h"
#import "XTIRFunction.h"
#import "XTIRBlock.h"
#import "XTIRInsn.h"
#import "XTIROperand.h"
#import "XTIRType.h"
#import "XTIRValue.h"
#import "XTIRSymbol.h"
#import "XTIRParCheck.h"

// `i32 <marker>(void) { return 1; }`, in a library's module: defined while
// the function or method it names is pure (#1589), and referred to by a
// client that relied on it. Mirrored in the port (Frontend.addPureMarker).
static void XTAddPureMarker(XTIRModule* mod, NSString* name)
    {
    XTIRBlock* b = [[XTIRBlock alloc] init];
    b.name = @"bb_entry";
    XTIRFunction* f = [[XTIRFunction alloc] initWithName:name
                                              returnType:[XTIRType i32Type]
                                              paramTypes:@[ [XTIRType memoryType] ]
                                              entryBlock:b];
    XTIRValue* mem = [[XTIRValue alloc] initWithValueId:[f allocateValueId]
                                                   type:[XTIRType memoryType]
                                                defSite:[XTIRDefSite parameterDef]];
    [f registerValue:mem];
    XTIRValue* v = [[XTIRValue alloc] initWithValueId:[f allocateValueId]
                                                 type:[XTIRType i32Type]
                                              defSite:[[XTIRDefSite alloc] initWithBlock:b insnIndex:0]];
    [f registerValue:v];
    [b.instructions addObject:[[XTIRInsn alloc] initWithOpcode:XTIROpConst
                                                        result:v
                                                      operands:@[ [XTIROperand immIWithType:[XTIRType i32Type] value:1] ]
                                                        dbgLoc:nil]];
    [b setTerminator:[[XTIRInsn alloc] initWithOpcode:XTIROpReturn
                                               result:nil
                                             operands:@[ [XTIROperand useWithValueId:v.valueId],
                                                         [XTIROperand useWithValueId:mem.valueId] ]
                                               dbgLoc:nil]];
    [mod addFunction:f];
    XTIRSymbol* sym = [XTIRSymbol functionWithName:name function:f type:nil];
    sym.attributes = @{@"banked" : @NO, @"cabi" : @NO, @"cloaked" : @NO, @"variadic" : @NO};
    [mod addSymbol:sym];
    }

// xtc-fe — IR-emitting frontend for the new-IR pipeline.
//
// Runs preprocess → lex → parse → sema → IR-lower → verify on a single
// .xc source file and writes the verified IR module as text (the format
// XTIRPrinter produces, which XTIRParser round-trips). xtcg-<arch>
// consumes that .ir text and produces target asm.
//
// Reuses XTCompilerDriver's command-line parser and the new
// compileFrontendForFile: entry point so the frontend's behaviour stays
// identical to the in-process driver path. Accepts the same -m, -I, -D,
// -O, -q, -V flags so a build system can blindly pass through what it
// gave to xtc.
//
// Usage:
//   xtc-fe [options] <input.xc> -o output.ir

#ifndef XTC_VERSION
#define XTC_VERSION "0.0"
#endif

/****************************************************************************\
|* Escape a token's text so one token is exactly one output line.
|*
|* The self-hosted lexer (selfhost/lexer/Lexer.xc) writes the SAME encoding, and
|* the two dumps are compared byte for byte — so this function's rules are a
|* contract between the two implementations, not a formatting choice. Backslash
|* first, then the three whitespace characters that would otherwise break the
|* one-token-one-line invariant.
\****************************************************************************/
// Where each definition in a -c object came from (#663): one line per name,
// `<symbol>\t<file basename>:<line>`, sorted — free functions and methods with
// a body, and initialised globals (a tentative `i32 g;` is a common, merged by
// design). The link refuses a name two objects define from different origins.
// The port's Origins.table, byte for byte.
static NSString* XTOriginTable(XTProgramNode* program)
    {
    NSMutableDictionary<NSString*, NSString*>* m = [NSMutableDictionary dictionary];
    void (^note)(NSString*, XTASTNode*) = ^(NSString* sym, XTASTNode* at) {
      if (!sym.length || !at.location.filename.length || m[sym])
          return;
      // Only what a user wrote: not a definition the compiler synthesised (a
      // `<class-names>` or `<conformance-helper>` source, a line of 0).
      if ([at.location.filename hasPrefix:@"<"] || at.location.line == 0)
          return;
      m[sym] = [NSString stringWithFormat:@"%@:%lu", at.location.filename.lastPathComponent,
                                          (unsigned long)at.location.line];
    };
    for (XTASTNode* d in program.declarations)
        {
        if (d.nodeKind == XTASTNodeKindFunctionDecl)
            {
            XTFunctionDeclNode* f = (XTFunctionDeclNode*)d;
            if (f.body)
                note(f.mangledName ?: f.funcName, f);
            }
        else if (d.nodeKind == XTASTNodeKindClassDecl)
            {
            XTClassDeclNode* c = (XTClassDeclNode*)d;
            // A class whose name has a `$` is the compiler's (a block's
            // `Blk$…`, a par block's): it has no source of its own.
            if ([c.className rangeOfString:@"$"].location != NSNotFound)
                continue;
            for (XTMethodDeclNode* mt in c.methods)
                if (mt.body)
                    note([NSString stringWithFormat:@"%@$%@", c.className, mt.mangledName ?: mt.methodName], mt);
            }
        else if (d.nodeKind == XTASTNodeKindVariableDecl)
            {
            XTVariableDeclNode* v = (XTVariableDeclNode*)d;
            if ((v.initialiser || v.constructorArgs.count) && !v.isExternalGlobal)
                note(v.varName, v);
            }
        }
    NSMutableString* out = [NSMutableString string];
    for (NSString* n in [m.allKeys sortedArrayUsingSelector:@selector(compare:)])
        [out appendFormat:@"%@\t%@\n", n, m[n]];
    return out;
    }

// A library's own declarations from the standard-library files it provides,
// name -> file (#1674): its classes, protocols, functions, structs, typedefs
// and enums, by the file each was declared in. As the port's stdDeclFiles.
static NSDictionary<NSString*, NSString*>* XTStdDeclFiles(XTProgramNode* program, NSDictionary<NSString*, NSString*>* files,
                                                          NSArray<NSString*>* privateDirs)
{
    NSMutableDictionary* out = [NSMutableDictionary dictionary];
    NSString* cwd = [[NSFileManager defaultManager] currentDirectoryPath];
    for (XTASTNode* d in program.declarations) {
        NSString* name = nil;
        if ([d isKindOfClass:[XTClassDeclNode class]]) {
            XTClassDeclNode* c = (XTClassDeclNode*)d;
            if (c.isExternal || c.isCategory) continue;
            name = c.className;
        } else if ([d isKindOfClass:[XTProtocolDeclNode class]]) {
            if (((XTProtocolDeclNode*)d).isExternal) continue;
            name = ((XTProtocolDeclNode*)d).protocolName;
        } else if ([d isKindOfClass:[XTFunctionDeclNode class]]) {
            name = ((XTFunctionDeclNode*)d).funcName;
        } else if ([d isKindOfClass:[XTStructDeclNode class]]) {
            name = ((XTStructDeclNode*)d).structName;
        } else if ([d isKindOfClass:[XTTypedefNode class]]) {
            name = ((XTTypedefNode*)d).aliasName;
        } else if ([d isKindOfClass:[XTEnumDeclNode class]]) {
            name = ((XTEnumDeclNode*)d).enumName;
        }
        NSString* fn = d.location.filename;
        if (!name.length || !fn.length) continue;
        NSString* f = files[fn];
        if (!f) {
            NSString* abs = fn.isAbsolutePath ? fn : [cwd stringByAppendingPathComponent:fn];
            f = files[abs] ?: files[[abs stringByStandardizingPath]];
        }
        // …or from a file under a --private directory (#1728). As the port.
        if (!f && privateDirs.count) {
            NSString* abs = [(fn.isAbsolutePath ? fn : [cwd stringByAppendingPathComponent:fn]) stringByStandardizingPath];
            for (NSString* p in privateDirs)
                if ([abs hasPrefix:[p stringByAppendingString:@"/"]]) { f = @"<private>"; break; }
        }
        if (f && !out[name]) out[name] = f;
    }
    return out;
}

// libRuntime's files for plugin hosts and their plugins (#1853): the classes
// and protocols they declare, and the block types they alone use, sorted. As
// the port's sharedClasses.
static NSArray<NSString*>* XTSharedClasses(XTProgramNode* program, NSDictionary<NSString*, NSString*>* files,
                                           NSDictionary<NSString*, NSString*>* blockFirst)
{
    NSMutableSet* out = [NSMutableSet set];
    NSString* cwd = [[NSFileManager defaultManager] currentDirectoryPath];
    // …and the block types they alone use: first named in one of them, which
    // are read last.
    for (NSString* b in blockFirst) {
        NSString* fn = blockFirst[b];
        NSString* abs = fn.isAbsolutePath ? fn : [cwd stringByAppendingPathComponent:fn];
        if (files[fn] || files[abs] || files[[abs stringByStandardizingPath]]) [out addObject:b];
    }
    for (XTASTNode* d in program.declarations) {
        NSString* name = nil;
        if ([d isKindOfClass:[XTClassDeclNode class]]) {
            XTClassDeclNode* c = (XTClassDeclNode*)d;
            if (c.isExternal || c.isCategory) continue;
            name = c.className;
        } else if ([d isKindOfClass:[XTProtocolDeclNode class]]) {
            if (((XTProtocolDeclNode*)d).isExternal) continue;
            name = ((XTProtocolDeclNode*)d).protocolName;
        }
        NSString* fn = d.location.filename;
        if (!name.length || !fn.length) continue;
        NSString* f = files[fn];
        if (!f) {
            NSString* abs = fn.isAbsolutePath ? fn : [cwd stringByAppendingPathComponent:fn];
            f = files[abs] ?: files[[abs stringByStandardizingPath]];
        }
        if (f) [out addObject:name];
    }
    return [out.allObjects sortedArrayUsingSelector:@selector(compare:)];
}

static NSString* XTEscapeTokenText(NSString* s)
    {
    // Escape per UTF-8 BYTE, not per unichar: the xtc lexer sees bytes, and a
    // non-ASCII character would otherwise dump as one \xE9 here and two bytes
    // there for the same input. Via NSData rather than UTF8String because a
    // string literal may contain an embedded NUL (`"\0"`), which would end a C
    // string early — and the xtc side, which carries a length, would not stop.
    NSData* utf8 = [s dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char* bytes = (const unsigned char*)utf8.bytes;
    NSMutableString* out = [NSMutableString stringWithCapacity:s.length + 8];
    for (NSUInteger bi = 0; bi < utf8.length; bi++)
        {
        unsigned c = bytes[bi];
        switch (c)
            {
        case '\\':
            [out appendString:@"\\\\"];
            break;
        case '\n':
            [out appendString:@"\\n"];
            break;
        case '\t':
            [out appendString:@"\\t"];
            break;
        case '\r':
            [out appendString:@"\\r"];
            break;
        default:
            if (c < 32 || c > 126)
                [out appendFormat:@"\\x%02X", c];
            else
                [out appendFormat:@"%c", (char)c];
            break;
            }
        }
    return out;
    }

/****************************************************************************\
|* --dump-tokens: lex ONE raw source file and print its token stream.
|*
|* Deliberately not the compile path: no preprocessing, no include resolution,
|* no sema. It exists to be the ORACLE for the xtc-language lexer (self-hosting
|* M4), which must produce an identical stream for the same input. Anything the
|* driver does around the lexer would be noise in that comparison.
|*
|* One line per token:  <line> <col> <type> <intValue> <escaped text>
|*
|* The type is the NUMERIC XTTokenType, not its name: the numbers are the
|* contract both implementations share, and a name table would be a second
|* thing to keep in sync. `intValue` is 0 for every token that carries no
|* integer payload.
\****************************************************************************/
static int XTDumpTokens(const char* path)
    {
    NSString* file = [NSString stringWithUTF8String:path];
    NSError* err = nil;
    NSString* src = [NSString stringWithContentsOfFile:file
                                              encoding:NSUTF8StringEncoding
                                                 error:&err];
    if (!src)
        {
        fprintf(stderr, "xcc-fe: cannot read '%s'\n", path);
        return 1;
        }

    XTDiagnosticEngine* diag = [[XTDiagnosticEngine alloc] init];
    XTLexer* lexer = [[XTLexer alloc] initWithSource:src
                                            filename:file
                                         diagnostics:diag];
    NSArray<XTToken*>* tokens = [lexer tokenise];

    NSMutableString* out = [NSMutableString string];
    for (XTToken* t in tokens)
        {
        [out appendFormat:@"%lu %lu %ld %lld %@\n",
                          (unsigned long)t.location.line,
                          (unsigned long)t.location.column,
                          (long)t.type,
                          (long long)t.intValue,
                          XTEscapeTokenText(t.value)];
        }
    fputs(out.UTF8String, stdout);
    return 0;
    }

/****************************************************************************\
|* --dump-pp: preprocess ONE file and print the result.
|*
|* The oracle for the xtc-language preprocessor (self-hosting M5), and like
|* --dump-tokens it is deliberately not the compile path: only the -I paths and
|* -D defines given on THIS command line are used, with no implicit platform
|* prelude, no automatic support/ include directories and no library paths. Both
|* implementations then see exactly the same configuration, so a difference in
|* the output is a difference in the preprocessor rather than in the driver
|* around it.
\****************************************************************************/
static int XTDumpPreprocessed(int argc, const char* argv[])
    {
    NSString* input = nil;
    NSMutableArray<NSString*>* includes = [NSMutableArray array];
    NSMutableArray<NSString*>* defines = [NSMutableArray array];

    for (int i = 1; i < argc; i++)
        {
        NSString* a = @(argv[i]);
        if ([a isEqualToString:@"--dump-pp"])
            continue;
        if ([a isEqualToString:@"-I"] && i + 1 < argc)
            {
            [includes addObject:@(argv[++i])];
            continue;
            }
        if ([a hasPrefix:@"-I"] && a.length > 2)
            {
            [includes addObject:[a substringFromIndex:2]];
            continue;
            }
        if ([a isEqualToString:@"-D"] && i + 1 < argc)
            {
            [defines addObject:@(argv[++i])];
            continue;
            }
        if ([a hasPrefix:@"-D"] && a.length > 2)
            {
            [defines addObject:[a substringFromIndex:2]];
            continue;
            }
        if (![a hasPrefix:@"-"])
            input = a;
        }
    if (!input)
        {
        fprintf(stderr, "xcc-fe: --dump-pp needs a file\n");
        return 1;
        }

    XTDiagnosticEngine* diag = [[XTDiagnosticEngine alloc] init];
    XTPreprocessor* pp = [[XTPreprocessor alloc] initWithDiagnostics:diag];
    pp.includePaths = includes;
    for (NSString* d in defines)
        {
        NSRange eq = [d rangeOfString:@"="];
        if (eq.location == NSNotFound)
            [pp defineMacro:d value:nil];
        else
            [pp defineMacro:[d substringToIndex:eq.location]
                      value:[d substringFromIndex:eq.location + 1]];
        }

    NSError* err = nil;
    NSString* out = [pp preprocessFile:input error:&err];
    // An unresolvable `#import` leaves a PARTIAL expansion and a diagnostic,
    // not nil. Reporting only the nil case made a missing include a silent
    // success: the oracle printed a short file, said nothing, and exited 0 —
    // and the differential harness read that as "the two agree".
    if (!out || diag.errorCount > 0)
        {
        [diag printAll];
        fprintf(stderr, "xcc-fe: cannot preprocess '%s'\n", input.UTF8String);
        return 1;
        }
    fputs(out.UTF8String, stdout);
    return 0;
    }

/****************************************************************************\
|* --dump-ast: preprocess, lex and parse ONE file, then print the AST.
|*
|* The oracle for the xtc-language parser (self-hosting M5). Sema does NOT run:
|* what is being compared is the tree the parser builds, and everything sema
|* stamps onto it afterwards (resolved methods, mangled names, inferred types)
|* would make the comparison a test of sema instead. See XTASTDumper for the
|* format, which is the contract between the two parsers.
\****************************************************************************/
// The implicit platform prelude, gated exactly as the compile path gates it
// (a Platform.xc anywhere on the -I list, XTCompilerDriver's
// resolvePlatformPrelude). The ast/sema dumps get it because the compile
// path has it — an oracle that parses a DIFFERENT unit than a real compile
// reads ambient-surface files as error files (task #36). --dump-pp and
// --dump-tokens stay bare: the pp/lexer differentials compare the raw file.
static void XTDumpApplyPrelude(XTPreprocessor* pp, NSArray<NSString*>* includes)
    {
    NSFileManager* fm = [NSFileManager defaultManager];
    for (NSString* dir in includes)
        {
        if ([fm fileExistsAtPath:
                    [dir stringByAppendingPathComponent:@"Platform.xc"]])
            {
            pp.platformPrelude = @"Platform.xc";
            return;
            }
        }
    }

static int XTDumpAST(int argc, const char* argv[])
    {
    NSString* input = nil;
    NSMutableArray<NSString*>* includes = [NSMutableArray array];
    NSMutableArray<NSString*>* defines = [NSMutableArray array];
    BOOL raw = NO; // --raw: skip preprocessing, parse the file as-is
    // --par-style=auto: parse as a compile with that style does, loops lifted
    // where their shape allows; when one is in a file that did not import the
    // par runtime, the file is read again with Par.xc imported (as the driver).
    BOOL parAuto = NO;

    for (int i = 1; i < argc; i++)
        {
        NSString* a = @(argv[i]);
        if ([a isEqualToString:@"--dump-ast"])
            continue;
        if ([a isEqualToString:@"--par-style=auto"])
            {
            parAuto = YES;
            continue;
            }
        if ([a isEqualToString:@"--raw"])
            {
            raw = YES;
            continue;
            }
        if ([a isEqualToString:@"-I"] && i + 1 < argc)
            {
            [includes addObject:@(argv[++i])];
            continue;
            }
        if ([a hasPrefix:@"-I"] && a.length > 2)
            {
            [includes addObject:[a substringFromIndex:2]];
            continue;
            }
        if ([a isEqualToString:@"-D"] && i + 1 < argc)
            {
            [defines addObject:@(argv[++i])];
            continue;
            }
        if ([a hasPrefix:@"-D"] && a.length > 2)
            {
            [defines addObject:[a substringFromIndex:2]];
            continue;
            }
        if (![a hasPrefix:@"-"])
            input = a;
        }
    if (!input)
        {
        fprintf(stderr, "xcc-fe: --dump-ast needs a file\n");
        return 1;
        }

    BOOL withPar = NO;
    BOOL withTensor = NO;
again:;
    XTDiagnosticEngine* diag = [[XTDiagnosticEngine alloc] init];
    NSString* source = nil;
    NSUInteger dumpGoal = 0;            // the file's #goal, as a compile honours it
    NSSet<NSString*>* dumpLibFiles = nil;
    if (raw)
        {
        source = [NSString stringWithContentsOfFile:input
                                           encoding:NSUTF8StringEncoding
                                              error:NULL];
        }
    else
        {
        XTPreprocessor* pp = [[XTPreprocessor alloc] initWithDiagnostics:diag];
        pp.includePaths = includes;
        XTDumpApplyPrelude(pp, includes);
        if (withPar)
            pp.autoImport = @"Par.xc";
        if (withTensor)
            pp.autoImport = pp.autoImport.length ? [pp.autoImport stringByAppendingString:@";TensorStorage.xc"] : @"TensorStorage.xc";
        for (NSString* d in defines)
            {
            NSRange eq = [d rangeOfString:@"="];
            if (eq.location == NSNotFound)
                [pp defineMacro:d value:nil];
            else
                [pp defineMacro:[d substringToIndex:eq.location]
                          value:[d substringFromIndex:eq.location + 1]];
            }
        source = [pp preprocessFile:input error:NULL];
        dumpGoal = pp.goalDirective;
        dumpLibFiles = pp.libraryFiles;
        }
    // Same silent-failure trap as --dump-pp: a missing `#import` yields a
    // partial expansion plus a diagnostic. Parsing it produced an EMPTY
    // `Program`, printed it, and exited 0 — which the harness could only read
    // as "the oracle stopped early", when what actually happened is that the
    // file never resolved.
    if (!source || diag.errorCount > 0)
        {
        [diag printAll];
        fprintf(stderr, "xcc-fe: cannot preprocess '%s'\n", input.UTF8String);
        return 1;
        }

    XTLexer* lexer = [[XTLexer alloc] initWithSource:source filename:input diagnostics:diag];
    NSArray<XTToken*>* tokens = [lexer tokenise];
    XTTypeTable* types = [[XTTypeTable alloc] init];
    XTParser* parser = [[XTParser alloc] initWithTokens:tokens
                                              typeTable:types
                                            diagnostics:diag];
    parser.goalDefault = dumpGoal;
    parser.libraryFiles = dumpLibFiles;
    parser.parAuto = parAuto;
    parser.tensorReady = withTensor;
    XTProgramNode* program = [parser parse];
    if (parAuto && !raw && !withPar && parser.parAutoWantsRuntime)
        {
        withPar = YES;
        goto again;
        }
    // A tensor type: TensorStorage.xc imported and read again, as a compile does.
    if (!raw && !withTensor && parser.tensorNames.count)
        {
        withTensor = YES;
        goto again;
        }
    if (!program)
        {
        fprintf(stderr, "xcc-fe: parse failed for '%s'\n", input.UTF8String);
        return 1;
        }
    fputs([XTASTDumper dump:program].UTF8String, stdout);
    return 0;
    }

/****************************************************************************\
|* --dump-sema: preprocess, lex, parse and ANALYSE one file, then print the
|* annotated AST.
|*
|* The oracle for the xtc-language semantic analyser (self-hosting M6). Same
|* tree as --dump-ast, with everything sema stamps onto it: resolved types, the
|* symbol each call resolved to, virtual slots, inferred storage. XTASTDumper
|* renders both from one walk, so the parser oracle and this one cannot drift.
|*
|* The analyser's knobs are PINNED here rather than taken from a target: ARC on,
|* flat heap, 8-byte pointers, 4-byte IEEE float, conformance through the
|* vtable, no itable protocols, not a library build. Sema's output genuinely
|* depends on several of them — vtable slot numbering, for one — so the two
|* implementations have to agree on the configuration before it is meaningful to
|* compare what they make of a program. The port hardcodes the same set.
\****************************************************************************/
static int XTDumpSema(int argc, const char* argv[])
    {
    NSString* input = nil;
    NSMutableArray<NSString*>* includes = [NSMutableArray array];
    NSMutableArray<NSString*>* defines = [NSMutableArray array];

    for (int i = 1; i < argc; i++)
        {
        NSString* a = @(argv[i]);
        if ([a isEqualToString:@"--dump-sema"])
            continue;
        if ([a isEqualToString:@"-I"] && i + 1 < argc)
            {
            [includes addObject:@(argv[++i])];
            continue;
            }
        if ([a hasPrefix:@"-I"] && a.length > 2)
            {
            [includes addObject:[a substringFromIndex:2]];
            continue;
            }
        if ([a isEqualToString:@"-D"] && i + 1 < argc)
            {
            [defines addObject:@(argv[++i])];
            continue;
            }
        if ([a hasPrefix:@"-D"] && a.length > 2)
            {
            [defines addObject:[a substringFromIndex:2]];
            continue;
            }
        if (![a hasPrefix:@"-"])
            input = a;
        }
    if (!input)
        {
        fprintf(stderr, "xcc-fe: --dump-sema needs a file\n");
        return 1;
        }

    [XTPointerType setHeapPointerWidth:8];
    [XTType setFloatWidth:4];
    [XTType setFloatIsIEEE:YES];
    [XTStructType setFieldAlignmentCap:8]; // match the arm64-shaped widths above

    // A program with a small float is read again with its routines imported
    // at the end, as a compile reads it (sema's packRoutines).
    NSUInteger packRoutines = 0;
    BOOL withTensor = NO;
    BOOL withSecret = NO;   // a secret (#1605): Memory.xc imported, as a compile does
    NSArray<NSString*>* kernels = nil;
again:;
    XTDiagnosticEngine* diag = [[XTDiagnosticEngine alloc] init];
    XTPreprocessor* pp = [[XTPreprocessor alloc] initWithDiagnostics:diag];
    pp.includePaths = includes;
    XTDumpApplyPrelude(pp, includes);
    if (packRoutines)
        pp.tailImport = [XTPreprocessor packTailImport:packRoutines];
    if (withTensor || withSecret)
        {
        NSMutableArray<NSString*>* imports = [NSMutableArray array];
        if (withTensor)
            [imports addObject:@"TensorStorage.xc"];
        if (withSecret)
            [imports addObjectsFromArray:@[ @"Memory.xc", @"Data.xc" ]];
        if (withTensor && kernels.count)
            [imports addObject:@"TensorPar.xc"];
        pp.autoImport = [imports componentsJoinedByString:@";"];
        }
    for (NSString* d in defines)
        {
        NSRange eq = [d rangeOfString:@"="];
        if (eq.location == NSNotFound)
            [pp defineMacro:d value:nil];
        else
            [pp defineMacro:[d substringToIndex:eq.location]
                      value:[d substringFromIndex:eq.location + 1]];
        }
    NSString* source = [pp preprocessFile:input error:NULL];
    if (!source || diag.errorCount > 0)
        {
        [diag printAll];
        fprintf(stderr, "xcc-fe: cannot preprocess '%s'\n", input.UTF8String);
        return 1;
        }

    XTLexer* lexer = [[XTLexer alloc] initWithSource:source filename:input diagnostics:diag];
    NSArray<XTToken*>* tokens = [lexer tokenise];
    XTTypeTable* types = [[XTTypeTable alloc] init];
    XTParser* parser = [[XTParser alloc] initWithTokens:tokens
                                              typeTable:types
                                            diagnostics:diag];
    parser.goalDefault = pp.goalDirective;     // a #goal in the file, as a compile honours it
    parser.libraryFiles = pp.libraryFiles;
    parser.tensorReady = withTensor;
    parser.tensorKernels = kernels;
    XTProgramNode* program = [parser parse];
    // A tensor type: TensorStorage.xc imported and read again, as a compile does.
    if (program && !withTensor && parser.tensorNames.count)
        {
        withTensor = YES;
        goto again;
        }
    if (program && !withSecret && parser.secretSeen)
        {
        withSecret = YES;
        goto again;
        }
    if (!program)
        {
        [diag printAll];
        fprintf(stderr, "xcc-fe: parse failed for '%s'\n", input.UTF8String);
        return 1;
        }

    XTSemanticAnalyzer* sema = [[XTSemanticAnalyzer alloc]
        initWithTypeTable:types
              diagnostics:diag];
    sema.allocator = @"heap";
    sema.heapBank = 0;
    sema.libraryBuild = NO;
    sema.itableProtocols = NO;
    sema.vtableConforms = YES;
    sema.tensorKernelsGiven = kernels;
    [sema setForwardClasses:[parser forwardClasses] files:[pp forwardFiles:[parser forwardClasses]]];   // as a compile (#1755)
    [sema analyzeProgram:program];
    // The kernels of its tensor expressions, written by the parse, as a
    // compile does.
    NSArray<NSString*>* wantKernels = [XTCompilerDriver tensorKernels:kernels with:[sema tensorKernelRequests]];
    if ((sema.packRoutines & ~packRoutines) || wantKernels)
        {
        packRoutines = packRoutines | sema.packRoutines;
        if (wantKernels)
            kernels = wantKernels;
        goto again;
        }
    // A parse or sema ERROR is reported but still dumps. The distinction that
    // matters for a differential oracle: a PREPROCESSOR failure means neither
    // side ever saw the source, so there is nothing to compare and the run
    // fails (#837); a parse or sema error is part of what the two
    // implementations must AGREE about — error recovery included — so the tree
    // built so far is printed and the exit status stays 0. Getting this
    // backwards would either hide a difference or report a fixture that is
    // MEANT to fail as a broken oracle on every run.
    if (diag.errorCount > 0)
        [diag printAll];

    fputs([XTASTDumper dumpWithSema:program].UTF8String, stdout);
    return 0;
    }

int main(int argc, const char* argv[])
    {
    @autoreleasepool
        {
        // Record argv[0] so the support tree is found relative to THIS binary.
        // An installed tool must not depend on the current directory to find
        // its own libraries.
        [XTCommandLineOptions setExecutablePath:argv[0]];
        for (int i = 1; i < argc; i++)
            {
            if (strcmp(argv[i], "-v") == 0 || strcmp(argv[i], "--version") == 0)
                {
                printf("xtc-fe %s\n", XTC_VERSION);
                return 0;
                }
            }

        for (int i = 1; i < argc; i++)
            {
            if (strcmp(argv[i], "--dump-ast") == 0)
                return XTDumpAST(argc, argv);
            }
        for (int i = 1; i < argc; i++)
            {
            if (strcmp(argv[i], "--dump-sema") == 0)
                return XTDumpSema(argc, argv);
            }

        for (int i = 1; i < argc; i++)
            {
            if (strcmp(argv[i], "--dump-pp") == 0)
                return XTDumpPreprocessed(argc, argv);
            }

        // --dump-tokens <file>: the M4 oracle. Handled before option parsing
        // because it shares none of the compile path's flags.
        for (int i = 1; i < argc; i++)
            {
            if (strcmp(argv[i], "--dump-tokens") != 0)
                continue;
            const char* path = (i + 1 < argc) ? argv[i + 1] : NULL;
            if (!path)
                {
                fprintf(stderr, "xcc-fe: --dump-tokens needs a file\n");
                return 1;
                }
            return XTDumpTokens(path);
            }

        XTCommandLineOptions* opts = [XTCommandLineOptions parseArgc:argc argv:argv];
        if (!opts)
            return 1;
        if (opts.inputFiles.count == 0)
            {
            fprintf(stderr, "xcc-fe: error: no input file\n");
            return 1;
            }
        if (opts.inputFiles.count > 1)
            {
            fprintf(stderr, "xcc-fe: error: multi-file inputs not supported\n");
            return 1;
            }

        // Force the new-IR path so XTCompilerDriver's include-path
        // resolution + macro setup match xtcg-* expectations even if
        // the caller didn't pass -fnew-ir.
        [opts setValue:@(YES) forKey:@"useNewIR"];

        XTCompilerDriver* driver =
            [[XTCompilerDriver alloc] initWithOptions:opts];
        // --dump-c-iface: print the auto-imported libc as xtc declarations and
        // stop. Needs the driver (library search paths, target pointer width),
        // so it is handled here rather than with the other dumps above.
        for (int i = 1; i < argc; i++)
            if (strcmp(argv[i], "--dump-c-iface") == 0)
                return [driver dumpCInterfaceDeclarations];

        XTIRModule* mod =
            [driver compileFrontendForFile:opts.inputFiles.firstObject];
        if (!mod)
            return 1;

        // The interface, before the IR is printed: a library defines a marker
        // for each function it says is pure (#1589), in its module. As the
        // port, which adds them after writing the interface.
        BOOL wantIface = (opts.emitLib || opts.compileOnly || opts.emitIface) && driver.analyzedProgram;
        // Only where clients honour them (arm64 and x86-64, whose loaders
        // check the markers); a wasm32 library writes no summary.
        NSString* pureCpu = [driver.options effectiveTarget].cpu;
        BOOL pureRow = [pureCpu isEqualToString:@"arm64"] || [pureCpu isEqualToString:@"x86_64"];
        BOOL pureLib = opts.emitLib && XTInterfaceAbiId.length && pureRow;
        [XTInterfaceSerializer setPure:(pureLib ? [XTIRParCheck pureFunctionsIn:mod] : nil)];
        // …and those that write through a pointer argument only at the
        // element an index argument names (#1774), on the same terms.
        [XTInterfaceSerializer setOwnIdx:(pureLib ? [XTIRParCheck ownIndexFunctionsIn:mod] : nil)];
        NSString* json = nil;
        if (wantIface)
            {
            // libRuntime: its files for plugin hosts and their plugins are not
            // its stdImports (#1853).
            [XTInterfaceSerializer setSharedStdNames:(opts.runtimeMembersFile.length && driver.sharedStdlibFiles.count
                                                      ? [NSSet setWithArray:driver.sharedStdlibFiles.allValues] : nil)];
            json = [XTInterfaceSerializer jsonForProgram:driver.analyzedProgram
                                           protocolSlots:driver.protocolSlots
                                             methodSlots:driver.virtualMethodSlots
                                                cImports:driver.cLibraryImports
                                            excludeFiles:driver.preludeFiles
                                              classTable:driver.classTableSymbol
                                             stdlibFiles:driver.stdlibFiles
                                                stdState:(opts.emitLib ? driver.stdStateHash : nil)
                                               stdHashes:(opts.emitLib ? driver.stdStateHashes : nil)
                                                 defines:(opts.emitLib ? driver.ownDefines : nil)];
            if (XTInterfaceAbiId.length && pureRow)
                for (NSString* ps in [XTInterfaceSerializer pureWritten])
                    XTAddPureMarker(mod, [NSString stringWithFormat:@"__xcc_pure_%@_%@", XTInterfaceAbiId, ps]);
            if (XTInterfaceAbiId.length && pureRow)
                for (NSString* os in [XTInterfaceSerializer ownIdxWritten])
                    XTAddPureMarker(mod, [NSString stringWithFormat:@"__xcc_ownidx_%@_%@", XTInterfaceAbiId, os]);
            // The standard library's copies (bindable, below) carry no effect
            // summaries: those describe the library's own functions.
            [XTInterfaceSerializer setPure:nil];
            [XTInterfaceSerializer setOwnIdx:nil];
            }

        NSString* irText = [XTIRPrinter stringFromModule:mod];
        NSString* outPath = opts.outputPath;
        if (outPath)
            {
            NSError* err = nil;
            [irText writeToFile:outPath
                     atomically:YES
                       encoding:NSUTF8StringEncoding
                          error:&err];
            if (err)
                {
                fprintf(stderr, "xcc-fe: cannot write '%s': %s\n",
                        outPath.UTF8String, err.localizedDescription.UTF8String);
                return 1;
                }
            if (!opts.quiet)
                {
                fprintf(stderr, "xcc-fe: IR -> '%s'\n", outPath.UTF8String);
                }
            // Write the DT_NEEDED sidecar (`<output>.needs`, one .so path per
            // line) so the dispatcher can record the dynamic dependencies it
            // can't see — it doesn't parse #import. Absent ⇒ no library imports.
            NSArray<NSString*>* needed = driver.neededLibraryPaths;
            NSString* needsPath = [outPath stringByAppendingPathExtension:@"needs"];
            if (needed.count > 0)
                {
                NSString* body = [[needed componentsJoinedByString:@"\n"]
                    stringByAppendingString:@"\n"];
                [body writeToFile:needsPath
                       atomically:YES
                         encoding:NSUTF8StringEncoding
                            error:NULL];
                }
            else
                {
                // Stale sidecar from a previous build of the same temp name
                // would mis-link; remove it.
                [[NSFileManager defaultManager] removeItemAtPath:needsPath error:NULL];
                }

            // --emit-lib: serialise the public declarations into `<output>.iface`,
            // which the dispatcher embeds in the library's `.xtc.iface` section so
            // an app can `#import <Lib>` it (B1: binary xtc modules).
            //
            // -c wants the SAME artifact for a different reason: it is the header
            // xtc otherwise lacks. A module that must know a class's layout and
            // vtable slot numbering without seeing its body reads this file — and
            // the numbering has to come from the DEFINING object, because a second
            // compilation cannot re-derive it and agree by luck.
            // private:docs/Design/separate-compilation.md stage 3.
            NSString* ifacePath = [outPath stringByAppendingPathExtension:@"iface"];
            if (wantIface)
                {
                // An xc library: its bindable standard-library files' classes
                // (#1762). As the port.
                if (json.length && opts.emitLib && driver.bindableFiles.count)
                    {
                    json = [XTInterfaceSerializer json:json withBindable:driver.bindableFiles
                                               program:driver.analyzedProgram];
                    // …and all each of those files declares, for a client
                    // whose copy of one declares otherwise (#1762). As the port.
                    NSMutableDictionary<NSString*, NSMutableSet<NSString*>*>* byName = [NSMutableDictionary dictionary];
                    for (NSString* p in driver.bindableFiles)
                        {
                        // Not one a program compiles from source: it is never taken.
                        if ([XTPreprocessor keepAsSource:p.lastPathComponent])
                            continue;
                        if (!byName[p.lastPathComponent])
                            byName[p.lastPathComponent] = [NSMutableSet set];
                        [byName[p.lastPathComponent] addObject:p];
                        }
                    NSString* cwd = [[NSFileManager defaultManager] currentDirectoryPath];
                    NSMutableDictionary<NSString*, NSArray<NSString*>*>* defs = [NSMutableDictionary dictionary];
                    for (NSString* n in byName)
                        {
                        NSMutableArray<NSString*>* d = [NSMutableArray array];
                        for (NSArray<NSString*>* fd in driver.definesWithFiles)
                            {
                            NSString* f = fd[0];
                            NSString* abs = [(f.isAbsolutePath ? f : [cwd stringByAppendingPathComponent:f]) stringByStandardizingPath];
                            if ([byName[n] containsObject:abs] || [byName[n] containsObject:f])
                                [d addObject:fd[1]];
                            }
                        defs[n] = [d sortedArrayUsingSelector:@selector(compare:)];
                        }
                    json = [XTInterfaceSerializer json:json withBindableDecls:byName program:driver.analyzedProgram
                                         protocolSlots:driver.protocolSlots methodSlots:driver.virtualMethodSlots
                                              cImports:driver.cLibraryImports defines:defs];
                    }
                // An xc library: the standard-library files it provides (#1695).
                if (json.length && !opts.runtimeMembersFile.length && driver.providedFiles.count)
                    json = [XTInterfaceSerializer json:json withProvides:driver.providedFiles];
                // …and which of its declarations those files made, which its
                // clients see only when they import the file or reach the
                // declaration through one they see (#1674).
                if (json.length && opts.emitLib && !opts.runtimeMembersFile.length
                    && (driver.providedFiles.count || opts.privateDirs.count))
                    json = [XTInterfaceSerializer json:json
                                         withStdDecls:XTStdDeclFiles(driver.analyzedProgram, driver.runtimeFileNames ?: @{},
                                                                     opts.privateDirs ?: @[])];
                // libRuntime: what it provides, its root file included.
                if (json.length && opts.runtimeMembersFile.length)
                    {
                    NSMutableArray* pv = [(driver.providedFiles ?: @[]) mutableCopy];
                    NSString* root = [opts.inputFiles.firstObject lastPathComponent];
                    NSString* list = [NSString stringWithContentsOfFile:opts.runtimeMembersFile encoding:NSUTF8StringEncoding error:NULL];
                    BOOL member = NO;
                    for (NSString* raw in [list componentsSeparatedByString:@"\n"])
                        if ([[raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] isEqualToString:root])
                            member = YES;
                    if (member && ![pv containsObject:root])
                        [pv addObject:root];
                    json = [XTInterfaceSerializer json:json withProvides:pv];
                    // …and its files for plugin hosts and their plugins, with
                    // the classes they declare and their hash (#1853).
                    if (json.length && driver.sharedStateHash.length)
                        json = [XTInterfaceSerializer json:json
                                         withPluginShared:[NSSet setWithArray:driver.sharedStdlibFiles.allValues].allObjects
                                                    state:driver.sharedStateHash
                                                  classes:XTSharedClasses(driver.analyzedProgram, driver.sharedStdlibFiles,
                                                                          driver.blockFirstFiles)];
                    }
                // A library of xc alone says so (#15): its clients stay all xc.
                if (json.length && opts.emitLib && driver.pureResolved)
                    json = [XTInterfaceSerializer jsonWithPure:json];
                // …and one built CPU-only, so its clients lock too (#1995).
                if (json.length && opts.emitLib && opts.parCpuOnly)
                    json = [XTInterfaceSerializer jsonWithParCpu:json];
                if (json.length)
                    {
                    [json writeToFile:ifacePath
                           atomically:YES
                             encoding:NSUTF8StringEncoding
                                error:NULL];
                    if (!opts.quiet)
                        fprintf(stderr, "xcc-fe: interface -> '%s'\n", ifacePath.UTF8String);
                    }
                }
            else
                {
                [[NSFileManager defaultManager] removeItemAtPath:ifacePath error:NULL];
                }
            // …and where each definition came from, for the link's clash check
            // (#663): `<output>.origins`, written beside the object by -c.
            NSString* originsPath = [outPath stringByAppendingPathExtension:@"origins"];
            if ((opts.emitLib || opts.compileOnly || opts.emitIface) && driver.analyzedProgram)
                [XTOriginTable(driver.analyzedProgram) writeToFile:originsPath atomically:YES
                                                         encoding:NSUTF8StringEncoding error:NULL];
            else
                [[NSFileManager defaultManager] removeItemAtPath:originsPath error:NULL];
            }
        else
            {
            fputs(irText.UTF8String, stdout);
            }
        return 0;
        }
    }
