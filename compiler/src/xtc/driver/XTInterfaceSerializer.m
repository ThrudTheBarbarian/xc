#import "XTInterfaceSerializer.h"
#import "XTASTNode.h"
#import "XTDeclNodes.h"
#import "XTType.h"
#import "XTArrayType.h"
#import "XTPointerType.h"

// The interface as CANONICAL JSON: no whitespace, object keys sorted by their
// UTF-8 bytes, `/` unescaped, a control byte as `\n`, `\t`, `\r` or `\u00XX`.
// The text is embedded in every library (`__XTC,__iface`, `.xtc.iface`, the
// wasm custom section), so it is part of the binary, and the shipped compiler
// writes the same bytes (`JsonVal.canonical`). NSJSONSerialization cannot give
// that: its pretty-printed form nearly doubles the section, and it sorts keys
// only on Apple platforms.
static void appendCanonicalString(NSMutableString *out, NSString *s) {
    NSData *utf8 = [s dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data];
    const unsigned char *p = utf8.bytes;
    NSMutableData *b = [NSMutableData dataWithCapacity:utf8.length + 2];
    [b appendBytes:"\"" length:1];
    for (NSUInteger i = 0; i < utf8.length; i++) {
        unsigned char c = p[i];
        char esc[8];
        if (c == '"' || c == '\\') { esc[0] = '\\'; esc[1] = (char)c; [b appendBytes:esc length:2]; }
        else if (c == '\n') [b appendBytes:"\\n" length:2];
        else if (c == '\t') [b appendBytes:"\\t" length:2];
        else if (c == '\r') [b appendBytes:"\\r" length:2];
        else if (c < 0x20) { snprintf(esc, sizeof esc, "\\u%04x", c); [b appendBytes:esc length:6]; }
        else [b appendBytes:&c length:1];
    }
    [b appendBytes:"\"" length:1];
    [out appendString:[[NSString alloc] initWithData:b encoding:NSUTF8StringEncoding] ?: @"\"\""];
}

// The class-layout id of the library being built (#1572), set by the driver
// for --emit-lib; nil otherwise.
NSString * _Nullable XTInterfaceAbiId = nil;

static void appendCanonicalJSON(NSMutableString *out, id v) {
    if ([v isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = v;
        NSArray *keys = [d.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            int c = strcmp(a.UTF8String, b.UTF8String);
            return c < 0 ? NSOrderedAscending : c > 0 ? NSOrderedDescending : NSOrderedSame;
        }];
        [out appendString:@"{"];
        BOOL first = YES;
        for (NSString *k in keys) {
            if (!first) [out appendString:@","];
            first = NO;
            appendCanonicalString(out, k);
            [out appendString:@":"];
            appendCanonicalJSON(out, d[k]);
        }
        [out appendString:@"}"];
    } else if ([v isKindOfClass:[NSArray class]]) {
        [out appendString:@"["];
        BOOL first = YES;
        for (id e in (NSArray *)v) {
            if (!first) [out appendString:@","];
            first = NO;
            appendCanonicalJSON(out, e);
        }
        [out appendString:@"]"];
    } else if ([v isKindOfClass:[NSString class]]) {
        appendCanonicalString(out, v);
    } else if ([v isKindOfClass:[NSNumber class]]) {
        // A BOOL boxes as 'c' (or 'B' where BOOL is C99 bool), and as 'C' under
        // GNUstep, whose BOOL is an unsigned char: missing that wrote
        // "optional":0 on Linux where macOS and the xc compiler write false.
        // Nothing else this file boxes is a char (the one integer, an enum
        // member's value, is int64_t).
        const char *t = [(NSNumber *)v objCType];
        if (t[0] == 'c' || t[0] == 'B' || t[0] == 'C')
            [out appendString:[(NSNumber *)v boolValue] ? @"true" : @"false"];
        else
            [out appendFormat:@"%lld", [(NSNumber *)v longLongValue]];
    } else {
        [out appendString:@"null"];
    }
}

// ── Typed collections (#1668) ──────────────────────────────────────────────
// A type's spelling with its collections' arguments, `Array<String>*`,
// `Map<String,Item>*`, `weak:Array<Item>*` (arguments as written, comma
// without a space, as the port's types are spelled); nil when nothing in it
// is a typed collection, so the erased `type` is all there is to say.
static NSString *genericSpelling(XTType *t) {
    if (!t) return nil;
    if ([t isKindOfClass:[XTPointerType class]]) {
        XTType *pe = ((XTPointerType *)t).pointeeType;
        NSString *inner = genericSpelling(pe);
        NSString *dn = t.displayName, *pdn = pe.displayName;
        if (!inner || !dn.length || !pdn.length) return nil;
        NSRange r = [dn rangeOfString:pdn options:NSBackwardsSearch];
        if (r.location == NSNotFound) return nil;
        return [dn stringByReplacingCharactersInRange:r withString:inner];
    }
    if (t.kind == XTTypeKindClass && t.collectionElementType && t.displayName.length) {
        NSMutableString *out = [NSMutableString stringWithFormat:@"%@<", t.displayName];
        if (t.collectionKeyType)
            [out appendFormat:@"%@,", genericSpelling(t.collectionKeyType) ?: (t.collectionKeyType.displayName ?: @"")];
        [out appendFormat:@"%@>", genericSpelling(t.collectionElementType) ?: (t.collectionElementType.displayName ?: @"")];
        return out;
    }
    return nil;
}

// A parameter's record: name, `secret` where set (#1605), the erased type,
// and the full spelling where it differs (#1668).
static NSDictionary *paramRecord(XTParamNode *p) {
    NSMutableDictionary *d = [@{ @"name": p.paramName ?: @"", @"type": p.paramType.displayName ?: @"void" } mutableCopy];
    if (p.isSecret) d[@"secret"] = @YES;
    NSString *g = genericSpelling(p.paramType);
    if (g) d[@"generic"] = g;
    return d;
}

// A field's or global's record, the same way.
static NSDictionary *typedRecord(NSString *name, XTType *t, NSString *spelled) {
    NSMutableDictionary *d = [@{ @"name": name ?: @"", @"type": spelled ?: @"void" } mutableCopy];
    NSString *g = genericSpelling(t);
    if (g) d[@"generic"] = g;
    return d;
}

// `genericReturns` beside `returns`: every return's full spelling, written
// only when one of them differs.
static void noteGenericReturns(NSMutableDictionary *d, NSArray<XTType *> *rets) {
    BOOL any = NO;
    NSMutableArray *g = [NSMutableArray array];
    for (XTType *r in rets) {
        NSString *s = genericSpelling(r);
        if (s) any = YES;
        [g addObject:s ?: (r.displayName ?: @"void")];
    }
    if (any) d[@"genericReturns"] = g;
}

// The identifiers of a type's spelling: each run of letters, digits and `_`
// not starting with a digit. As the port's IfaceImport.identifiers.
static void genericIdents(NSString *s, NSMutableSet<NSString *> *out) {
    NSUInteger n = s.length, i = 0;
    while (i < n) {
        unichar c = [s characterAtIndex:i];
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_')) { i++; continue; }
        NSUInteger j = i;
        while (j < n) {
            unichar d = [s characterAtIndex:j];
            if (!((d >= 'a' && d <= 'z') || (d >= 'A' && d <= 'Z') || (d >= '0' && d <= '9') || d == '_')) break;
            j++;
        }
        [out addObject:[s substringWithRange:NSMakeRange(i, j - i)]];
        i = j;
    }
}

// The names an interface already makes its clients resolve: those in every
// erased type it writes (`type`, `parent`, `target`, `sender`, `returns`, a
// class's `protocols`), and the types it declares (the `name` of each record
// in its top-level `classes`, `protocols`, `enums`, `structs`, `typedefs` and
// `blocks`).
static void genericNamesIn(id v, NSMutableSet<NSString *> *out) {
    if ([v isKindOfClass:[NSArray class]]) {
        for (id e in (NSArray *)v) genericNamesIn(e, out);
        return;
    }
    if (![v isKindOfClass:[NSDictionary class]]) return;
    NSDictionary *d = v;
    for (NSString *k in d) {
        id e = d[k];
        if ([k isEqualToString:@"type"] || [k isEqualToString:@"parent"] || [k isEqualToString:@"target"]
            || [k isEqualToString:@"sender"]) {
            if ([e isKindOfClass:[NSString class]]) genericIdents(e, out);
        } else if ([k isEqualToString:@"returns"] || [k isEqualToString:@"protocols"]) {
            if ([e isKindOfClass:[NSArray class]])
                for (id x in (NSArray *)e) {
                    if ([x isKindOfClass:[NSString class]]) genericIdents(x, out);
                    else genericNamesIn(x, out);
                }
        } else if (![k isEqualToString:@"generic"] && ![k isEqualToString:@"genericReturns"]) {
            genericNamesIn(e, out);
        }
    }
}

static BOOL genericKnown(NSString *s, NSSet<NSString *> *names) {
    NSMutableSet<NSString *> *ids = [NSMutableSet set];
    genericIdents(s, ids);
    return [ids isSubsetOfSet:names];
}

// A copy of `v` with each full spelling kept only where every name in it is
// one of `names`; elsewhere the erased spelling stands.
static id genericPruned(id v, NSSet<NSString *> *names) {
    if ([v isKindOfClass:[NSArray class]]) {
        NSMutableArray *out = [NSMutableArray array];
        for (id e in (NSArray *)v) [out addObject:genericPruned(e, names)];
        return out;
    }
    if (![v isKindOfClass:[NSDictionary class]]) return v;
    NSDictionary *d = v;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *k in d) {
        id e = d[k];
        if ([k isEqualToString:@"generic"]) {
            if ([e isKindOfClass:[NSString class]] && genericKnown(e, names)) out[k] = e;
        } else if ([k isEqualToString:@"genericReturns"]) {
            NSArray *rets = [d[@"returns"] isKindOfClass:[NSArray class]] ? d[@"returns"] : nil;
            if (![e isKindOfClass:[NSArray class]] || rets.count != ((NSArray *)e).count) continue;
            NSMutableArray *g = [NSMutableArray array];
            BOOL differs = NO;
            for (NSUInteger i = 0; i < rets.count; i++) {
                id x = ((NSArray *)e)[i];
                id keep = ([x isKindOfClass:[NSString class]] && genericKnown(x, names)) ? x : rets[i];
                if (![keep isEqual:rets[i]]) differs = YES;
                [g addObject:keep];
            }
            if (differs) out[k] = g;
        } else {
            out[k] = genericPruned(e, names);
        }
    }
    return out;
}

// The interface `root` with its full spellings pruned to the names it already
// makes a client resolve (#1668): a client never meets a type name through a
// collection's argument that it could not meet before.
static NSDictionary *genericPrunedRoot(NSDictionary *root) {
    NSMutableSet<NSString *> *names = [NSMutableSet set];
    genericNamesIn(root, names);
    for (NSString *list in @[ @"classes", @"protocols", @"enums", @"structs", @"typedefs", @"blocks" ])
        for (id r in ([root[list] isKindOfClass:[NSArray class]] ? root[list] : @[]))
            if ([r isKindOfClass:[NSDictionary class]] && [r[@"name"] isKindOfClass:[NSString class]])
                [names addObject:r[@"name"]];
    return genericPruned(root, names);
}

// Whether `text` names the block type `name*` (#1622): the name followed by
// `*`, and not the tail of a longer name. A signature that takes a block
// mangles it into its own name (`Blk$void$Blk$u32$u32$P`), which is no use of
// `Blk$u32$u32`; its base names that one through its parameters instead.
static BOOL namesBlockType(NSString *text, NSString *name) {
    NSString *want = [name stringByAppendingString:@"*"];
    NSRange r = NSMakeRange(0, text.length);
    for (;;) {
        NSRange f = [text rangeOfString:want options:NSLiteralSearch range:r];
        if (f.location == NSNotFound) return NO;
        unichar c = f.location ? [text characterAtIndex:f.location - 1] : ' ';
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '$'))
            return YES;
        r = NSMakeRange(f.location + 1, text.length - f.location - 1);
    }
}

// "access": "internal" | "protected" | "private" (#943), only when the member
// is not public, so an interface without marked members is unchanged and an
// old one reads as public. As the port's IfaceWrite.accessKv.
static void noteAccess(NSMutableDictionary *d, NSUInteger a) {
    if (a == XTAccessInternal) d[@"access"] = @"internal";
    else if (a == XTAccessProtected) d[@"access"] = @"protected";
    else if (a == XTAccessPrivate) d[@"access"] = @"private";
}

@implementation XTInterfaceSerializer

/****************************************************************************\
|* The block signatures an interface's types name (#1622). A block type is a
|* pointer to its signature's base class (`Blk$void$K$P*`), which every unit
|* spelling the signature makes for itself, so a client that never spelled it
|* had no class for the type. Each is written as its base's `invoke`
|* (positional parameters, its return), sorted by name; a signature named only
|* by another's parameters is included too. Empty when the interface names
|* none, so such an interface reads exactly as before.
\****************************************************************************/
+ (NSArray *)blockSignaturesFor:(XTProgramNode *)program namedIn:(NSString *)text {
    NSMutableDictionary<NSString *, XTMethodDeclNode *> *bases = [NSMutableDictionary dictionary];
    for (XTASTNode *d in program.declarations) {
        if (![d isKindOfClass:[XTClassDeclNode class]]) continue;
        XTClassDeclNode *c = (XTClassDeclNode *)d;
        if (![c.className hasPrefix:@"Blk$"]) continue;
        for (XTMethodDeclNode *m in c.methods)
            if ([m.methodName isEqualToString:@"invoke"]) bases[c.className] = m;
    }
    NSArray *names = [bases.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        int c = strcmp(a.UTF8String, b.UTF8String);
        return c < 0 ? NSOrderedAscending : c > 0 ? NSOrderedDescending : NSOrderedSame;
    }];
    NSMutableString *seen = [text mutableCopy];
    NSMutableDictionary<NSString *, NSDictionary *> *found = [NSMutableDictionary dictionary];
    for (BOOL grew = YES; grew;) {
        grew = NO;
        for (NSString *nm in names) {
            if (found[nm] || !namesBlockType(seen, nm)) continue;
            NSDictionary *md = [self dictForMethod:bases[nm] inClass:nil];
            NSDictionary *e = @{ @"name": nm, @"params": md[@"params"], @"returns": md[@"returns"] };
            found[nm] = e;
            appendCanonicalJSON(seen, e);
            grew = YES;
        }
    }
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *nm in names)
        if (found[nm]) [out addObject:found[nm]];
    return out;
}

// One class's record as `classes` holds it: its ivars (not the static ones),
// methods, parent, protocols and the flags below. `bindable` uses the same
// record (#1762). As the port's IfaceWrite.classDecl.
+ (NSDictionary *)dictForClass:(XTClassDeclNode *)c {
    NSMutableArray *ivars = [NSMutableArray array];
    for (XTVariableDeclNode *v in c.ivars) {
        // A `static` ivar occupies no instance slot — it is a module
        // global private to this unit. Emitting it here would insert a
        // phantom field into every importer's layout and shift every
        // ivar after it.
        if (v.isStatic) continue;
        // A private or internal field stays in the record, at its offset,
        // for the layout a client needs; its access says the client may not
        // name it (#943). Both only when set. As the port.
        NSMutableDictionary *iv = [typedRecord(v.varName, v.declaredType, v.declaredType.displayName) mutableCopy];
        noteAccess(iv, v.accessLevel);
        if (v.isReadonly) iv[@"readonly"] = @YES;
        [ivars addObject:iv];
    }
    // Its public static fields (#1991): a client reaches one as `Class.field`,
    // through the library's own global. Only when there is one, so no other
    // interface changes. As the port.
    NSMutableArray *statics = [NSMutableArray array];
    for (XTVariableDeclNode *v in c.ivars)
        if (v.isStatic && v.accessLevel == XTAccessPublic)
            [statics addObject:typedRecord(v.varName, v.declaredType, v.declaredType.displayName)];
    NSMutableArray *methods = [NSMutableArray array];
    for (XTMethodDeclNode *m in c.methods) [methods addObject:[self dictForMethod:m inClass:c.className]];
    // XG-NIB designable surface: the `outlet` fields and `:action`
    // methods Rocks reflects on to offer connections and validate wires.
    NSMutableArray *outlets = [NSMutableArray array];
    for (XTVariableDeclNode *v in c.ivars) {
        if (!v.isOutlet) continue;
        [outlets addObject:@{ @"name": v.varName ?: @"",
                              @"type": v.declaredType.displayName ?: @"void" }];
    }
    NSMutableArray *actions = [NSMutableArray array];
    for (XTMethodDeclNode *m in c.methods) {
        if (!m.isAction) continue;
        NSString *senderType = m.parameters.firstObject.paramType.displayName ?: @"Object@";
        [actions addObject:@{ @"name": m.methodName ?: @"",
                              @"sender": senderType }];
    }
    NSMutableDictionary *cd = [@{ @"name":      c.className ?: @"",
                                 @"parent":    c.parentName ?: @"",
                                 @"protocols": c.protocolNames ?: @[],
                                 @"ivars":     ivars,
                                 @"methods":   methods } mutableCopy];
    // A class this module instantiates. A client that only calls its
    // static methods would otherwise run the INSTANCE init on the
    // class's static block before the first call (the static-class
    // idiom's guard, which skips instantiated classes but could not
    // tell): Bignum.init's virtual setZero() called through that
    // block's empty vtable, in every split-built compiler file that
    // signs. Written only when true, so no other interface changes.
    if (c.usedByNew)
        cd[@"instantiated"] = @YES;
    // A class whose $dealloc this module defines, written or
    // generated (#1707): a client references it rather than
    // generating its own. Only when true.
    if (c.hasDealloc)
        cd[@"dealloc"] = @YES;
    if (statics.count)
        cd[@"statics"] = statics;
    if (outlets.count || actions.count) {
        cd[@"designable"] = @YES;
        cd[@"outlets"]    = outlets;
        cd[@"actions"]    = actions;
    }
    return cd;
}

+ (NSString*)canonicalJSON:(id)value {
    NSMutableString *out = [NSMutableString string];
    appendCanonicalJSON(out, value);
    return out;
}

// A protocol's interface record: its name and methods. `protocols` and
// `bindable` write it (#1762). As the port's IfaceWrite.classDecl(…, false).
+ (NSDictionary *)dictForProtocol:(XTProtocolDeclNode *)p {
    NSMutableArray *methods = [NSMutableArray array];
    for (XTMethodDeclNode *m in p.methods) [methods addObject:[self dictForMethod:m inClass:nil]];
    return @{ @"name": p.protocolName ?: @"", @"methods": methods };
}

// While json:withBindableDecls: writes one standard-library file's
// declarations: that file's absolute paths, and every other declaration is
// left out (#1762). As the port's gIfaceOnly.
static NSSet<NSString*>* sOnlyFiles;

// An xc library's interface: each standard-library file `bindable` lists, with
// all it declares as an interface writes a module's own and its #defines
// (`bindableDecls`, file name -> those lists). A client built from a copy of
// the file whose declarations differ takes the file from here, as it takes a
// file a library provides (#1762). `files` is file name -> its absolute
// paths, `defines` file name -> its macros. As the port's withBindableDecls.
+ (NSString*)json:(NSString*)json withBindableDecls:(NSDictionary<NSString*, NSSet<NSString*>*>*)files
          program:(XTProgramNode*)program protocolSlots:(NSDictionary*)protocolSlots
      methodSlots:(NSDictionary*)methodSlots cImports:(NSArray<NSString*>*)cImports
          defines:(NSDictionary<NSString*, NSArray<NSString*>*>*)defines {
    if (!files.count || ![json hasPrefix:@"{"]) return json;
    [self setPure:nil];
    [self setOwnIdx:nil];
    // Not `categories`: a bindable file's classes are its own, and what a
    // module adds to an imported class is not that file's.
    NSArray<NSString*>* keys = @[ @"typedefs", @"enums", @"structs", @"classes", @"protocols", @"functions",
                                  @"globals", @"globalsExported", @"methodSlots", @"protocolSlots", @"blocks" ];
    NSMutableDictionary* perFile = [NSMutableDictionary dictionary];
    for (NSString* n in [files.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        sOnlyFiles = files[n];
        NSArray* defs = defines[n];
        NSString* one = [self jsonForProgram:program protocolSlots:protocolSlots methodSlots:methodSlots
                                    cImports:cImports excludeFiles:[NSSet set] classTable:nil stdlibFiles:nil
                                    stdState:nil stdHashes:nil defines:defs];
        sOnlyFiles = nil;
        NSDictionary* r = one ? [NSJSONSerialization JSONObjectWithData:[one dataUsingEncoding:NSUTF8StringEncoding]
                                                                options:0 error:NULL] : nil;
        if (![r isKindOfClass:[NSDictionary class]]) continue;
        // A file that declares nothing has no entry. As the port.
        BOOL any = defs.count > 0;
        for (NSString* k in keys)
            if (![k isEqualToString:@"globalsExported"] && [r[k] respondsToSelector:@selector(count)] && [r[k] count] > 0)
                any = YES;
        if (!any) continue;
        NSMutableDictionary* entry = [NSMutableDictionary dictionary];
        for (NSString* k in keys)
            if (r[k]) entry[k] = r[k];
        if (defs.count) entry[@"defines"] = defs;
        perFile[n] = entry;
    }
    NSMutableDictionary* root = [[NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding]
                                                                 options:NSJSONReadingMutableContainers error:nil] mutableCopy];
    if (!root) return json;
    root[@"bindableDecls"] = perFile;
    NSMutableString *out = [NSMutableString string];
    appendCanonicalJSON(out, root);
    return out;
}

// An xc library's interface: the standard-library files it compiles as its
// own copies (the prelude, the kept-as-source ones), whose method bodies it
// exports, each with the classes and the protocols it declares (`bindable`,
// file name -> {classes, protocols}). A client built from other sources of one
// compares its own declarations with these, and where they agree binds the
// library's bodies (#1762). An instantiation (`Name$T`) is each image's own
// and is left out. As the port's withBindable.
+ (NSString*)json:(NSString*)json withBindable:(NSSet<NSString*>*)files program:(XTProgramNode *)program {
    if (!files.count || ![json hasPrefix:@"{"]) return json;
    NSString* cwd = [[NSFileManager defaultManager] currentDirectoryPath];
    NSMutableDictionary<NSString*, NSDictionary*>* perFile = [NSMutableDictionary dictionary];
    for (XTASTNode* d in program.declarations) {
        BOOL proto = [d isKindOfClass:[XTProtocolDeclNode class]];
        if (![d isKindOfClass:[XTClassDeclNode class]] && !proto) continue;
        NSString* name = proto ? ((XTProtocolDeclNode*)d).protocolName : ((XTClassDeclNode*)d).className;
        if (!name.length || [name containsString:@"$"]) continue;
        NSString* df = d.location.filename;
        if (!df.length) continue;
        NSString* abs = [(df.isAbsolutePath ? df : [cwd stringByAppendingPathComponent:df]) stringByStandardizingPath];
        if (![files containsObject:abs]) continue;
        NSString* key = abs.lastPathComponent;
        if (!perFile[key]) perFile[key] = @{ @"classes": [NSMutableArray array], @"protocols": [NSMutableArray array] };
        if (proto)
            [perFile[key][@"protocols"] addObject:[self dictForProtocol:(XTProtocolDeclNode*)d]];
        else
            [perFile[key][@"classes"] addObject:[self dictForClass:(XTClassDeclNode*)d]];
    }
    if (!perFile.count) return json;
    NSData* data = [json dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableDictionary* root = [[NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil] mutableCopy];
    if (!root) return json;
    root[@"bindable"] = perFile;
    NSMutableString *out = [NSMutableString string];
    appendCanonicalJSON(out, genericPrunedRoot(root));
    return out;
}

// libRuntime: the files it carries for plugin hosts and their plugins
// (#1853), left out of its `stdImports` (a client that names it does not
// import them) and listed with their classes and their hash instead. As the
// port's withPluginShared.
static NSSet<NSString *> *sSharedStdNames = nil;
+ (void)setSharedStdNames:(nullable NSSet<NSString*>*)names
{
    sSharedStdNames = [names copy];
}

+ (NSString*)json:(NSString*)json withPluginShared:(NSArray<NSString*>*)names state:(NSString*)state
          classes:(NSArray<NSString*>*)classes
{
    if (!names.count || !state.length || !json.length)
        return json;
    NSMutableDictionary *root = [[NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding]
                                                                  options:NSJSONReadingMutableContainers
                                                                    error:NULL] mutableCopy];
    if (![root isKindOfClass:[NSDictionary class]])
        return json;
    root[@"pluginShared"] = [names sortedArrayUsingSelector:@selector(compare:)];
    root[@"pluginSharedClasses"] = [classes ?: @[] sortedArrayUsingSelector:@selector(compare:)];
    root[@"pluginSharedState"] = state;
    NSMutableString *out = [NSMutableString string];
    appendCanonicalJSON(out, root);
    return out;
}

+ (NSString*)json:(NSString*)json withProvides:(NSArray<NSString*>*)names
{
    if (!names.count || !json.length)
        return json;
    NSMutableDictionary *root = [[NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding]
                                                                  options:NSJSONReadingMutableContainers
                                                                    error:NULL] mutableCopy];
    if (![root isKindOfClass:[NSDictionary class]])
        return json;
    root[@"provides"] = [names sortedArrayUsingSelector:@selector(compare:)];
    NSMutableString *out = [NSMutableString string];
    appendCanonicalJSON(out, root);
    return out;
}

// An xc library's interface: which of its declarations come from the
// standard-library files it provides (`stdDecls`, name -> file), out of
// `candidates`, kept to those the interface declares (#1674). As the port.
+ (NSString*)json:(NSString*)json withStdDecls:(NSDictionary<NSString*, NSString*>*)candidates
{
    if (!candidates.count || !json.length)
        return json;
    NSMutableDictionary *root = [[NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding]
                                                                  options:NSJSONReadingMutableContainers
                                                                    error:NULL] mutableCopy];
    if (![root isKindOfClass:[NSDictionary class]])
        return json;
    NSMutableSet *declared = [NSMutableSet set];
    for (NSString *list in @[@"classes", @"protocols", @"functions", @"structs", @"typedefs", @"enums"])
        for (NSDictionary *r in ([root[list] isKindOfClass:[NSArray class]] ? root[list] : @[]))
            if ([r isKindOfClass:[NSDictionary class]] && [r[@"name"] isKindOfClass:[NSString class]])
                [declared addObject:r[@"name"]];
    NSMutableDictionary *kept = [NSMutableDictionary dictionary];
    for (NSString *k in candidates)
        if ([declared containsObject:k])
            kept[k] = candidates[k];
    if (!kept.count)
        return json;
    root[@"stdDecls"] = kept;
    NSMutableString *out = [NSMutableString string];
    appendCanonicalJSON(out, root);
    return out;
}

// A library built with --par-devices=cpu (#1995): `"parDevices": "cpu"`, so a
// program that links it takes the CPU lock too. As the port's withParCpu.
+ (NSString*)jsonWithParCpu:(NSString*)json
{
    if (!json.length)
        return json;
    NSMutableDictionary *root = [[NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding]
                                                                  options:NSJSONReadingMutableContainers
                                                                    error:NULL] mutableCopy];
    if (![root isKindOfClass:[NSDictionary class]])
        return json;
    root[@"parDevices"] = @"cpu";
    NSMutableString *out = [NSMutableString string];
    appendCanonicalJSON(out, root);
    return out;
}

+ (NSString*)jsonWithPure:(NSString*)json
{
    if (!json.length)
        return json;
    NSMutableDictionary *root = [[NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding]
                                                                  options:NSJSONReadingMutableContainers
                                                                    error:NULL] mutableCopy];
    if (![root isKindOfClass:[NSDictionary class]])
        return json;
    root[@"pure"] = @YES;
    NSMutableString *out = [NSMutableString string];
    appendCanonicalJSON(out, root);
    return out;
}

// The library's functions the lowering found pure (#1589), by symbol, and
// those the interface then wrote as such, methods and functions apart (the
// port writes every class before any function). Mirrored in the port
// (IfaceWrite.setPure).
static NSSet<NSString *> *gIfacePure = nil;
static NSMutableArray<NSString *> *gIfacePureMethods = nil;
static NSMutableArray<NSString *> *gIfacePureFunctions = nil;

+ (void)setPure:(NSSet<NSString *> *)pure {
    gIfacePure = [pure copy];
    gIfacePureMethods = [NSMutableArray array];
    gIfacePureFunctions = [NSMutableArray array];
}

+ (NSArray<NSString *> *)pureWritten {
    return [(gIfacePureMethods ?: @[]) arrayByAddingObjectsFromArray:gIfacePureFunctions ?: @[]];
}

// `"effects": "pure"` for a function or static method whose result depends on
// its arguments' values alone (#1589), only when set: other interfaces stay
// byte-stable.
static void noteEffects(NSMutableDictionary *d, NSString *sym, NSMutableArray<NSString *> *written) {
    if (!gIfacePure || !sym.length || ![gIfacePure containsObject:sym])
        return;
    d[@"effects"] = @"pure";
    [written addObject:sym];
}

// The library's own-index writers (#1774), by symbol, each with its pairs
// (pointer argument, index argument), flat, and those the interface then
// wrote as such, methods and functions apart. Mirrored in the port
// (IfaceWrite.setOwnIdx).
static NSDictionary<NSString *, NSArray<NSNumber *> *> *gIfaceOwnIdx = nil;
static NSMutableArray<NSString *> *gIfaceOwnIdxMethods = nil;
static NSMutableArray<NSString *> *gIfaceOwnIdxFunctions = nil;

+ (void)setOwnIdx:(NSDictionary<NSString *, NSArray<NSNumber *> *> *)ownIdx {
    gIfaceOwnIdx = [ownIdx copy];
    gIfaceOwnIdxMethods = [NSMutableArray array];
    gIfaceOwnIdxFunctions = [NSMutableArray array];
}

+ (NSArray<NSString *> *)ownIdxWritten {
    return [(gIfaceOwnIdxMethods ?: @[]) arrayByAddingObjectsFromArray:gIfaceOwnIdxFunctions ?: @[]];
}

// `"writes": [[p, k], ...]` for a function or static method that writes
// through its pointer argument p only at the element its index argument k
// names (#1774), in order, only when set; a pure one says "pure" alone.
static void noteWrites(NSMutableDictionary *d, NSString *sym, NSMutableArray<NSString *> *written) {
    if (!gIfaceOwnIdx || !sym.length)
        return;
    if (gIfacePure && [gIfacePure containsObject:sym])
        return;
    NSArray<NSNumber *> *pk = gIfaceOwnIdx[sym];
    if (pk.count < 2)
        return;
    NSMutableArray *pairs = [NSMutableArray array];
    for (NSUInteger i = 0; i + 1 < pk.count; i += 2)
        [pairs addObject:@[ @(pk[i].longLongValue), @(pk[i + 1].longLongValue) ]];
    d[@"writes"] = pairs;
    [written addObject:sym];
}

// One method signature → dict {name, static, varargs, symbol, params[], returns[]}.
// `symbol` is the body's exported name in the .so. For a class method that's the
// lowering convention `Class$method` (matches .dynsym); protocol methods carry no
// symbol (they're reached through a conforming class's vtable slot).
+ (NSDictionary *)dictForMethod:(XTMethodDeclNode *)m inClass:(nullable NSString *)cls {
    NSMutableArray *params = [NSMutableArray array];
    // `secret:` (#1605) and a full spelling (#1668) only where set, so every
    // other interface keeps its bytes.
    for (XTParamNode *p in m.parameters) [params addObject:paramRecord(p)];
    NSMutableArray *rets = [NSMutableArray array];
    for (XTType *r in m.returnTypes) [rets addObject:r.displayName ?: @"void"];
    NSString *bare = m.mangledName.length ? m.mangledName : (m.methodName ?: @"");
    NSString *symbol = cls.length ? [NSString stringWithFormat:@"%@$%@", cls, bare] : @"";
    NSMutableDictionary *d = [@{ @"name":     m.methodName ?: @"",
              @"static":   @(m.isStatic),
              @"varargs":  @(m.isVarArgs),
              @"optional": @(m.isOptional),   // a protocol's `optional` must round-trip,
                                              // else an importer re-checks conformance and
                                              // demands a method the class may legally omit
              @"symbol":   symbol,
              @"params":   params,
              @"returns":  rets } mutableCopy];
    noteGenericReturns(d, m.returnTypes);
    // §4.3b: a chain-dispatched method must round-trip AS one, so an importer
    // can refuse a client-side override (the iface has no chain shape to give
    // it). Written only when set, keeping every other iface byte-stable.
    if (m.isChainMethod) d[@"chain"] = @YES;
    // A final method takes no vtable slot. Written only when set, so an
    // importer leaves it out of the numbering too: without it, every file that
    // saw the class through its interface counted one more slot than the file
    // that defined it (#393).
    if (m.isFinal) d[@"final"] = @YES;
    // A method that returns its class by value says so, as a function does.
    if (m.byValueReturn) d[@"byValue"] = @YES;
    // `throws`: a client passes the hidden error slot and tests it (#1438).
    if (m.throwsError) d[@"throws"] = @YES;
    // `secret:` on the result (#1605): a client's value is secret too.
    if (m.isSecretResult) d[@"secretResult"] = @YES;
    // Its access level (#943), when not public: a client refuses what it may
    // not call. A record without the key is public.
    noteAccess(d, m.accessLevel);
    // A static method whose result depends on its arguments alone (#1589).
    if (m.isStatic) noteEffects(d, symbol, gIfacePureMethods);
    // …or writes through a pointer argument at its own index (#1774): one
    // with no hidden argument, so its pairs count the declared ones.
    if (m.isStatic && !m.throwsError && !m.isVarArgs && !m.byValueReturn)
        noteWrites(d, symbol, gIfaceOwnIdxMethods);
    // `:operator(pattern)`, as "<shape> <names…>", so a client of a library
    // class resolves its operators (and gives up pointer arithmetic for them)
    // as the library itself does. Written only when set.
    if (m.operatorShape)
        d[@"operator"] = [[@[ m.operatorShape ] arrayByAddingObjectsFromArray:m.operatorOperands ?: @[]]
                             componentsJoinedByString:@" "];
    // `:precedence(...)` on an operator of the class's own shape, as its spec
    // (">*,right"), so a client parses the operator as the library does.
    if (m.operatorShape && m.operatorPrecedence.length && ![m.operatorPrecedence hasPrefix:@"?"])
        d[@"precedence"] = m.operatorPrecedence;
    return d;
}

// A global's type as the interface spells it: an unsized array (`T a[] =
// {…}`) takes its count from the list in sema, which sets elementCount in
// place, while the type's display name was built at parse time and still
// reads `T[]`; the interface publishes the size a client needs, `T[n]`, as
// the port does.
+ (NSString *)globalTypeSpelling:(XTVariableDeclNode *)v {
    NSString *gty = v.declaredType.displayName ?: @"void";
    if ([v.declaredType isKindOfClass:[XTArrayType class]] && [gty hasSuffix:@"[]"]
        && ((XTArrayType *)v.declaredType).elementCount > 0)
        gty = [NSString stringWithFormat:@"%@[%lu]", ((XTArrayType *)v.declaredType).elementType.displayName,
                                          (unsigned long)((XTArrayType *)v.declaredType).elementCount];
    return gty;
}

// Whether a declaration is AMBIENT (#1635 factors this out of the record
// loop): the prelude's, the standard library's, or the compiler's own, so
// not this module's to export.
+ (BOOL)isAmbient:(XTASTNode *)d
     excludeFiles:(NSSet<NSString *> *)excludeFiles
      stdlibFiles:(NSDictionary<NSString *, NSString *> *)stdlibFiles {
    NSString *cwd = [[NSFileManager defaultManager] currentDirectoryPath];
        // Prelude-originated declarations are the AMBIENT surface — every
        // unit already has them, so they are not this module's to export
        // (task #36). Locations carry the #line spelling; anchor at the cwd
        // exactly as the preprocessor keyed its set.
        // A declaration with no source position at all is the compiler's own
        // (a runtime helper declaration), not this module's public surface.
        // Mirrors the shipped compiler's first `ambient()` test.
        if (!d.location.filename.length) return YES;
        // The tensor classes the compiler writes (`<tensor>`): every module
        // writes its own, from the tensor types it names, so they are not
        // this module's to export.
        if ([d.location.filename isEqualToString:@"<tensor>"]) return YES;
        // Writing one standard-library file's declarations: all but its own
        // (#1762). As the port.
        if (sOnlyFiles) {
            NSString *df = d.location.filename;
            NSString *abs = df.isAbsolutePath ? df : [cwd stringByAppendingPathComponent:df];
            return ![sOnlyFiles containsObject:[abs stringByStandardizingPath]];
        }
        if (excludeFiles.count && d.location.filename.length) {
            NSString *df = d.location.filename;
            NSString *abs = df.isAbsolutePath ? df
                : [cwd stringByAppendingPathComponent:df];
            if ([excludeFiles containsObject:[abs stringByStandardizingPath]])
                return YES;
        }
        // …and the standard library imported outside the prelude (bug 637):
        // every unit can import the same file, so its classes are not this
        // module's to export. `stdImports` below names the files instead.
        if (stdlibFiles.count && d.location.filename.length) {
            NSString *df = d.location.filename;
            NSString *abs = df.isAbsolutePath ? df
                : [cwd stringByAppendingPathComponent:df];
            if (stdlibFiles[[abs stringByStandardizingPath]]) return YES;
        }
    return NO;
}

// The public globals a library exports (#1635): those the interface records.
// As the port's publicGlobal.
+ (NSSet<NSString *> *)publicGlobalNamesIn:(XTProgramNode *)program
                              excludeFiles:(NSSet<NSString *> *)excludeFiles
                               stdlibFiles:(NSDictionary<NSString *, NSString *> *)stdlibFiles {
    NSMutableSet<NSString *> *out = [NSMutableSet set];
    for (XTASTNode *d in program.declarations) {
        if (![d isKindOfClass:[XTVariableDeclNode class]]) continue;
        XTVariableDeclNode *v = (XTVariableDeclNode *)d;
        if (!v.varName.length || [v.varName hasPrefix:@"__xcc_"] || v.isExternalGlobal || v.isStatic) continue;
        if ([self isAmbient:d excludeFiles:excludeFiles stdlibFiles:stdlibFiles]) continue;
        [out addObject:v.varName];
    }
    return out;
}

+ (NSString *)jsonForProgram:(XTProgramNode *)program {
    return [self jsonForProgram:program protocolSlots:nil methodSlots:nil];
}

+ (NSString *)jsonForProgram:(XTProgramNode *)program
               protocolSlots:(NSDictionary *)protocolSlots
                 methodSlots:(NSDictionary *)methodSlots {
    return [self jsonForProgram:program protocolSlots:protocolSlots
                    methodSlots:methodSlots cImports:nil];
}

+ (NSString *)jsonForProgram:(XTProgramNode *)program
               protocolSlots:(NSDictionary *)protocolSlots
                 methodSlots:(NSDictionary *)methodSlots
                    cImports:(NSArray<NSString *> *)cImports {
    return [self jsonForProgram:program protocolSlots:protocolSlots
                    methodSlots:methodSlots cImports:cImports excludeFiles:nil];
}

+ (NSString *)jsonForProgram:(XTProgramNode *)program
               protocolSlots:(NSDictionary *)protocolSlots
                 methodSlots:(NSDictionary *)methodSlots
                    cImports:(NSArray<NSString *> *)cImports
                excludeFiles:(NSSet<NSString *> *)excludeFiles {
    return [self jsonForProgram:program protocolSlots:protocolSlots
                    methodSlots:methodSlots cImports:cImports
                   excludeFiles:excludeFiles classTable:nil];
}

+ (NSString *)jsonForProgram:(XTProgramNode *)program
               protocolSlots:(NSDictionary *)protocolSlots
                 methodSlots:(NSDictionary *)methodSlots
                    cImports:(NSArray<NSString *> *)cImports
                excludeFiles:(NSSet<NSString *> *)excludeFiles
                  classTable:(NSString *)classTable {
    return [self jsonForProgram:program protocolSlots:protocolSlots
                    methodSlots:methodSlots cImports:cImports
                   excludeFiles:excludeFiles classTable:classTable stdlibFiles:nil];
}

+ (NSString *)jsonForProgram:(XTProgramNode *)program
               protocolSlots:(NSDictionary *)protocolSlots
                 methodSlots:(NSDictionary *)methodSlots
                    cImports:(NSArray<NSString *> *)cImports
                excludeFiles:(NSSet<NSString *> *)excludeFiles
                  classTable:(NSString *)classTable
                 stdlibFiles:(NSDictionary<NSString *, NSString *> *)stdlibFiles {
    return [self jsonForProgram:program protocolSlots:protocolSlots methodSlots:methodSlots cImports:cImports
                   excludeFiles:excludeFiles classTable:classTable stdlibFiles:stdlibFiles stdState:nil
                      stdHashes:nil defines:nil];
}

+ (NSString *)jsonForProgram:(XTProgramNode *)program
               protocolSlots:(NSDictionary *)protocolSlots
                 methodSlots:(NSDictionary *)methodSlots
                    cImports:(NSArray<NSString *> *)cImports
                excludeFiles:(NSSet<NSString *> *)excludeFiles
                  classTable:(NSString *)classTable
                 stdlibFiles:(NSDictionary<NSString *, NSString *> *)stdlibFiles
                    stdState:(NSString *)stdState
                   stdHashes:(NSDictionary<NSString *, NSString *> *)stdHashes
                     defines:(NSArray<NSString *> *)defines {
    if (!program) return nil;
    NSMutableArray *classes   = [NSMutableArray array];
    NSMutableArray *categories = [NSMutableArray array]; // methods added to imported classes
    NSMutableArray *protocols = [NSMutableArray array];
    NSMutableArray *enums     = [NSMutableArray array];
    NSMutableArray *structs   = [NSMutableArray array];
    NSMutableArray *functions = [NSMutableArray array];   // free (non-method) functions
    NSMutableArray *globals   = [NSMutableArray array];   // global variables
    NSMutableSet<NSString *> *globalSeen = [NSMutableSet set];   // each once (#1635)
    NSMutableArray *typedefs  = [NSMutableArray array];   // type aliases

    for (XTASTNode *d in program.declarations) {
        if ([self isAmbient:d excludeFiles:excludeFiles stdlibFiles:stdlibFiles]) continue;
        if ([d isKindOfClass:[XTClassDeclNode class]]) {
            XTClassDeclNode *c = (XTClassDeclNode *)d;
            // A class that ARRIVED through an import is not this module's to
            // re-export: its record belongs to its own library's interface,
            // and re-serialising it here (a) collides with that record in any
            // client importing both libraries, and (b) after a category
            // merge would leak this module's chain methods into the class's
            // method list, where a client would read them as plain methods
            // and direct-call the base body past every override (§4.3b).
            // A client that wants the type imports the library that owns it.
            if (c.isExternal) {
                // …but what THIS module added to it is (2026-11-01): a
                // category's `final` and `static` methods, which no client can
                // override and which therefore need no chain slot — a client
                // calls their symbols directly, as this module does. A
                // category method that can be overridden stays private to the
                // module, as before: its chain shape is not in the interface.
                NSMutableArray *added = [NSMutableArray array];
                for (XTMethodDeclNode *m in c.methods) {
                    if (![m.importedCategoryHost isEqualToString:c.className]) continue;
                    if (!m.body || !(m.isFinal || m.isStatic)) continue;
                    NSMutableDictionary *md = [[self dictForMethod:m inClass:c.className] mutableCopy];
                    md[@"final"] = @YES;
                    [added addObject:md];
                }
                if (added.count)
                    [categories addObject:@{ @"host": c.className ?: @"", @"methods": added }];
                continue;
            }
            // A COMPILER-GENERATED class: `BlkImpl$N`, the `Blk$…` shapes.
            // `$` is the hex-literal prefix in this language, so it cannot
            // appear in a name anybody wrote — the test is exact, not a
            // heuristic. These must not be published: the name is a per-unit
            // ORDINAL, so two libraries that both use blocks each export
            // `BlkImpl$0` and a client importing both collides on it, and no
            // client could name one anyway. The shipped compiler drops them
            // (it happens to have no position on the node, which is a
            // different rule for the same decision — spelled explicitly on
            // both sides now, because a contract spelled two ways drifts).
            if ([c.className containsString:@"$"]) continue;
            [classes addObject:[self dictForClass:c]];
        } else if ([d isKindOfClass:[XTStructDeclNode class]]) {
            // Structs are part of the API just as much as classes are: a library that
            // takes `XGRect` in a method signature is unusable without the type. They
            // were never emitted, so the NAME appeared all over the interface (inside
            // signatures, as a string) while the TYPE was nowhere — the client could
            // not declare `XGRect r;` at all, and worse, a `XGRect` PARAMETER parsed
            // as u8 and miscompiled silently.
            XTStructDeclNode *st = (XTStructDeclNode *)d;
            if (st.structName.length == 0) continue;      // anonymous: not nameable
            NSMutableArray *fields = [NSMutableArray array];
            for (XTVariableDeclNode *v in st.fields) {
                [fields addObject:@{ @"name": v.varName ?: @"",
                                     @"type": v.declaredType.displayName ?: @"void" }];
            }
            [structs addObject:@{ @"name": st.structName, @"fields": fields,
                                  @"packed": @(st.isPacked) }];
        } else if ([d isKindOfClass:[XTTypedefNode class]]) {
            // A type ALIAS. `typedef struct {...} Foo;` is covered by the struct export
            // (the alias names a struct type, which we emit); this carries the plain
            // `typedef <type> <alias>;` form so the client can spell the alias too.
            XTTypedefNode *td = (XTTypedefNode *)d;
            if (td.aliasName.length == 0 || !td.targetType) continue;
            [typedefs addObject:@{ @"name":   td.aliasName,
                                   @"target": td.targetType.displayName ?: @"void" }];
        } else if ([d isKindOfClass:[XTFunctionDeclNode class]]) {
            // A library's free functions are API too. Only DEFINED ones (body != nil):
            // a body-less decl in the library's own source is a prototype for something
            // it imported, not something it exports.
            XTFunctionDeclNode *f = (XTFunctionDeclNode *)d;
            if (!f.body || f.funcName.length == 0) continue;
            // Compiler-generated internal helpers (`_xtc_obj_conforms` and the
            // XG-NIB synthesis functions) are injected into EVERY module — they are
            // per-module implementation, not API. Keeping them out of the interface
            // stops a client that imports this library from seeing a second
            // declaration and redefining its own injected copy.
            if ([f.funcName hasPrefix:@"_xtc_"]) continue;
            // …and the class-layout symbol (#1572), the compiler's in every library.
            if ([f.funcName hasPrefix:@"__xcc_class_abi_"]) continue;
            NSMutableArray *params = [NSMutableArray array];
            for (XTParamNode *pn in f.parameters) [params addObject:paramRecord(pn)];
            NSMutableArray *rets = [NSMutableArray array];
            for (XTType *r in f.returnTypes) [rets addObject:r.displayName ?: @"void"];
            NSMutableDictionary *fj = [@{ @"name":    f.funcName,
                                          @"symbol":  f.mangledName.length ? f.mangledName : f.funcName,
                                          @"varargs": @(f.isVarArgs),
                                          @"params":  params,
                                          @"returns": rets } mutableCopy];
            noteGenericReturns(fj, f.returnTypes);
            // An `extern` function passes a 16-bit float by C's convention, so
            // a client calls it that way (only said where it matters).
            BOOL takesPack = NO;
            if (f.returnTypes.count == 1) takesPack = f.returnTypes[0].isCPack;
            for (XTParamNode *pn in f.parameters) takesPack = takesPack || pn.paramType.isCPack;
            if (f.isExtern && takesPack)
                fj[@"extern"] = @YES;
            // A bare class return is a reference unless the body returns an
            // instance; the lowering decided which from the body, and a client
            // sees no body. Written only when set.
            if (f.byValueReturn)
                fj[@"byValue"] = @YES;
            // `throws`: a client passes the hidden error slot and tests it (#1438).
            if (f.throwsError)
                fj[@"throws"] = @YES;
            if (f.isSecretResult)
                fj[@"secretResult"] = @YES;
            noteEffects(fj, fj[@"symbol"], gIfacePureFunctions);
            if (!f.throwsError && !f.isVarArgs && !f.byValueReturn)
                noteWrites(fj, fj[@"symbol"], gIfaceOwnIdxFunctions);
            [functions addObject:fj];
        } else if ([d isKindOfClass:[XTVariableDeclNode class]]) {
            XTVariableDeclNode *v = (XTVariableDeclNode *)d;
            if (v.varName.length == 0) continue;
            // The compiler's own (#1572 class-layout references, #1635
            // stamps): not API.
            if ([v.varName hasPrefix:@"__xcc_"]) continue;
            // Only a public global (#1635): one this module defines (not a
            // bodyless `extern`, nor one an interface declared), not `static`,
            // each once. As the port's publicGlobal.
            if (v.isExternalGlobal || v.isStatic) continue;
            if ([globalSeen containsObject:v.varName]) continue;
            [globalSeen addObject:v.varName];
            // An unsized array (`T a[] = {…}`) takes its count from the list
            // in sema, which sets elementCount in place; the type's display
            // name was built at parse time and still reads `T[]`. The
            // interface publishes the size a client needs, `T[n]`, as the
            // port does.
            NSString *gty = [self globalTypeSpelling:v];
            // How it starts: an initialiser, a class held by value (an object
            // in the library's data), or zero. As the port's globalInit.
            NSString *ginit = v.declaredType.kind == XTTypeKindClass ? @"instance"
                              : (v.initialiser ? @"data" : @"zero");
            NSMutableDictionary *gj = [typedRecord(v.varName, v.declaredType, gty) mutableCopy];
            gj[@"init"] = ginit;
            [globals addObject:gj];
        } else if ([d isKindOfClass:[XTProtocolDeclNode class]]) {
            XTProtocolDeclNode *p = (XTProtocolDeclNode *)d;
            // Another library's protocol, imported: a client that wants it
            // imports the library that owns it (bug 443).
            if (p.isExternal) continue;
            [protocols addObject:[self dictForProtocol:p]];
        } else if ([d isKindOfClass:[XTEnumDeclNode class]]) {
            XTEnumDeclNode *e = (XTEnumDeclNode *)d;
            // `$imported_constants` is the synthesised bucket holding the enum
            // constants THIS module imported from ITS libraries (on arm9, libc is
            // auto-imported, so every module has one). It is a private artefact of
            // how this module was built, not part of the API it exports — and
            // serialising it into the interface made every client that imports an
            // xtc library fail to compile outright: the client synthesises its own
            // bucket of the same name, and sema rejects the duplicate enum.
            if ([e.enumName isEqualToString:@"$imported_constants"]) continue;
            NSMutableArray *members = [NSMutableArray array];
            for (XTEnumMemberNode *mem in e.members) {
                [members addObject:@{ @"name":  mem.memberName ?: @"",
                                      @"value": @(mem.resolvedValue) }];
            }
            [enums addObject:@{ @"name": e.enumName ?: @"", @"members": members }];
        }
    }


    // Slot maps carry the WHOLE unit's numbering; restrict both to the

    // declarations that survived the exclude filter, or a pruned iface

    // still names prelude types (the importer resolves every class a

    // _cls_<C>_… label mentions — 'String' was the first casualty).

    NSMutableSet<NSString *> *keptClasses = [NSMutableSet set];

    for (NSDictionary *c in classes) [keptClasses addObject:c[@"name"] ?: @""];

    NSMutableSet<NSString *> *keptProtos = [NSMutableSet set];

    for (NSDictionary *p in protocols) [keptProtos addObject:p[@"name"] ?: @""];

    NSMutableDictionary *prunedMethodSlots = [NSMutableDictionary dictionary];

    // …and the slots this module assigned to classes it does NOT export: the
    // AMBIENT ones (String, Object, Array — the prelude). They are not this
    // library's declarations to publish, and 115 is right to keep them out of
    // `classes`. But the library still ASSUMED a vtable layout for them, and
    // under shared-everything wasm the object a client hands in carries the
    // CLIENT's table. With the assumption published nowhere, the library
    // indexed slot 110 of a 16-slot table (bug 091).
    //
    // A separate key, deliberately: these are an ABI assumption, not an export,
    // and merging them into methodSlots would make a client believe the library
    // declares String.
    NSMutableDictionary *ambientSlots = [NSMutableDictionary dictionary];

    for (NSString *label in methodSlots) {

        if (![label hasPrefix:@"_cls_"]) continue;

        NSString *rest = [label substringFromIndex:5];

        BOOL owned = NO;

        for (NSString *cn in keptClasses) {

            if ([rest hasPrefix:[cn stringByAppendingString:@"_"]]) {

                prunedMethodSlots[label] = methodSlots[label];

                owned = YES;

                break;

            }

        }

        // …but NOT a compiler-generated class. `BlkImpl$N` is a per-unit
        // ORDINAL, so its slot number means nothing to anyone else — the same
        // reason its DECLARATION is not published. `$` is the hex-literal
        // prefix and cannot occur in a name anybody wrote, so the test is
        // exact.
        // A block's per-signature BASE class (`Blk$void`, `Blk$u32$u16`) is
        // not an ordinal: every module that names the signature synthesises
        // the same class, and a block made in one module is called in
        // another through its `invoke` slot. A client that numbered it
        // itself called whatever the library kept at its own number (a
        // RunLoop wake hook set by a library, called by the client's post,
        // crashed). So its slots are published as the prelude's are.
        BOOL blockBase = [rest hasPrefix:@"Blk$"];
        // The test is on the class and method name, not the whole label: an
        // overload's label carries its parameter types after `__`
        // (`Bundle_dataForResourceWithSourceUrl__pCString_..._pCBlk$void$u32$Data$P`),
        // and a block parameter's type has `$` in it. The label was taken for a
        // generated class's and its slot left out, where the shipped compiler,
        // which tests the class name, kept it.
        NSRange params = [rest rangeOfString:@"__"];
        NSString *head = params.location == NSNotFound ? rest : [rest substringToIndex:params.location];
        if (!owned && (blockBase || [head rangeOfString:@"$"].location == NSNotFound))
            ambientSlots[label] = methodSlots[label];

    }

    NSMutableDictionary *prunedProtoSlots = [NSMutableDictionary dictionary];

    for (NSString *pn in protocolSlots)

        if ([keptProtos containsObject:pn]) prunedProtoSlots[pn] = protocolSlots[pn];


    NSDictionary *root = @{ @"version":   @1,
                            // Interface FORMAT version, checked on import.
                            // One shared /opt/xcc/3p tree serves every
                            // installed compiler version, so an incompatible
                            // interface must be a clear diagnostic, not a
                            // misparse. Bump on any change a strict reader of
                            // the previous format would misread.
                            @"ifaceVersion": @3,
                            // This v3 interface records `throws` (#1438); a
                            // reader refuses a v3 without it.
                            @"throwsKnown": @YES,
                            @"classes":   classes,
                            @"protocols": protocols,
                            @"enums":     enums,
                            @"structs":   structs,
                            @"functions": functions,
                            @"globals":   globals,
                            // Each global listed is exported (#1635): a client
                            // declares them. An older library's list named
                            // globals it did not export, and is not used so.
                            @"globalsExported": @YES,
                            @"typedefs":  typedefs,
                            @"protocolSlots": prunedProtoSlots,
                            @"methodSlots":   prunedMethodSlots,
                            @"ambientSlots":  ambientSlots,
                            @"cImports":      cImports      ?: @[] };
    // Categories on imported classes, only when there are any, so an
    // interface without them reads exactly as before.
    if (categories.count) {
        NSMutableDictionary *withCats = [root mutableCopy];
        withCats[@"categories"] = categories;
        root = withCats;
    }
    // The module's class table (`Object.newInstanceOfClass`). Only when there
    // is one, so an interface without it reads exactly as before.
    if (classTable.length) {
        NSMutableDictionary *withTable = [root mutableCopy];
        withTable[@"classTable"] = classTable;
        root = withTable;
    }
    // A library's class-layout id (#1572): its clients reference
    // __xcc_class_abi_<generation>_<id>, which it defines.
    if (XTInterfaceAbiId.length) {
        NSMutableDictionary *withAbi = [root mutableCopy];
        withAbi[@"abi"] = XTInterfaceAbiId;
        root = withAbi;
    }
    // The standard-library files this module was built with (bug 637), by
    // name within the library directory and sorted: the client imports each
    // as source. Only when there are any, so an interface without them reads
    // exactly as before. A prelude file is ambient already and not listed.
    NSMutableSet<NSString *> *stdNames = [NSMutableSet set];
    for (NSString *path in stdlibFiles)
        if (![excludeFiles containsObject:path] && ![sSharedStdNames containsObject:stdlibFiles[path]])
            [stdNames addObject:stdlibFiles[path]];
    if (stdNames.count) {
        NSMutableDictionary *withStd = [root mutableCopy];
        withStd[@"stdImports"] = [stdNames.allObjects sortedArrayUsingSelector:@selector(compare:)];
        root = withStd;
    }
    // A library's standard-library state (XTCompilerDriver.stdStateHash): a
    // client built from the same sources binds to it. Only when there is one.
    if (stdState.length) {
        NSMutableDictionary *withState = [root mutableCopy];
        withState[@"stdState"] = stdState;
        root = withState;
    }
    // …and each of those files' own hash, by name, so a client built from
    // other sources can name the files that differ. Only when there are any.
    if (stdHashes.count) {
        NSMutableDictionary *withHashes = [root mutableCopy];
        withHashes[@"stdHashes"] = stdHashes;
        root = withHashes;
    }
    // A library's own #defines (XTPreprocessor.ownDefines), which a client
    // defines on importing it. Only when there are any.
    if (defines.count) {
        NSMutableDictionary *withDefines = [root mutableCopy];
        withDefines[@"defines"] = defines;
        root = withDefines;
    }
    // The block signatures its types name (#1622). Only when there are any.
    {
        NSMutableString *text = [NSMutableString string];
        appendCanonicalJSON(text, root);
        NSArray *blocks = [self blockSignaturesFor:program namedIn:text];
        if (blocks.count) {
            NSMutableDictionary *withBlocks = [root mutableCopy];
            withBlocks[@"blocks"] = blocks;
            root = withBlocks;
        }
    }
    NSMutableString *out = [NSMutableString string];
    appendCanonicalJSON(out, genericPrunedRoot(root));
    return out;
}

@end
