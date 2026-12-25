#import "XTParser+Private.h"
#import "XTLexer.h"

/****************************************************************************\
|* `:ipc` protocols (private:docs/Design/ipc.md §3). From the protocol's
|* members the parser writes, as source text appended to the token stream:
|* a SecureCodable record per method's arguments and per its reply
|* (`<P>_<m>Reply`), the proxy `_XtIPC_<P>_Proxy` (each method, and a blocking
|* `<m>Wait`), its maker, the worker's dispatcher, and `_XtP_<P>.ipc()`, the
|* IPCInterface (IPC.xc). Mirrored in the port's Parser.xc (ipcMember,
|* ipcSource), text for text.
\****************************************************************************/
@implementation XTParser (IPC)

- (NSMutableArray*)ipcSplitFrom:(NSUInteger)a to:(NSUInteger)b tokens:(NSArray<XTToken*>*)toks
    {
    NSMutableArray* out = [NSMutableArray array];
    NSMutableArray* cur = [NSMutableArray array];
    NSUInteger depth = 0;
    for (NSUInteger i = a; i < b; i++)
        {
        XTToken* t = toks[i];
        XTTokenType ty = t.type;
        if (depth == 0 && ty == XTTokenComma)
            {
            [out addObject:cur];
            cur = [NSMutableArray array];
            continue;
            }
        if (ty == XTTokenLParen || ty == XTTokenLBracket || ty == XTTokenLBrace || ty == XTTokenLess) depth++;
        if (ty == XTTokenRParen || ty == XTTokenRBracket || ty == XTTokenRBrace || ty == XTTokenGreater) depth--;
        [cur addObject:t];
        }
    if (cur.count)
        [out addObject:cur];
    return out;
    }

// [type, name] of one parameter's tokens; the name @"" when there is none.
- (NSArray<NSString*>*)ipcParam:(NSArray<XTToken*>*)ts
    {
    NSUInteger n = ts.count;
    NSString* nm = @"";
    XTToken* last = ts[n - 1];
    if (n >= 2 && last.type == XTTokenIdentifier && ![self.typeTable isTypeName:last.value])
        {
        nm = last.value;
        n--;
        }
    NSMutableString* t = [NSMutableString string];
    for (NSUInteger k = 0; k < n; k++)
        [t appendString:ts[k].value];
    return @[ t, nm ];
    }

- (nullable NSArray*)ipcMemberFrom:(NSUInteger)from to:(NSUInteger)to
    {
    NSArray<XTToken*>* toks = self.tokens;
    XTToken* at = toks[from];
    NSUInteger lp = from;
    while (lp < to && toks[lp].type != XTTokenLParen)
        lp++;
    if (lp >= to || lp == from)
        return nil;
    NSMutableString* ret = [NSMutableString string];
    for (NSUInteger k = from; k + 1 < lp; k++)
        [ret appendString:toks[k].value];
    NSString* name = toks[lp - 1].value;
    if (![ret isEqualToString:@"void"])
        {
        [self.diagnostics emitError:[NSString stringWithFormat:@"an :ipc method returns void, and '%@' returns %@: a result comes back through a reply block", name, ret]
                                 at:at.location];
        return nil;
        }
    NSUInteger rp = lp + 1, depth = 1;
    while (rp < to)
        {
        XTTokenType ty = toks[rp].type;
        if (ty == XTTokenLParen) depth++;
        if (ty == XTTokenRParen && --depth == 0) break;
        rp++;
        }
    NSArray* groups = [self ipcSplitFrom:lp + 1 to:rp tokens:toks];
    NSMutableArray* params = [NSMutableArray array];
    NSMutableArray* reply = [NSMutableArray array];
    BOOL hasReply = NO;
    for (NSUInteger g = 0; g < groups.count; g++)
        {
        NSArray<XTToken*>* ts = groups[g];
        XTToken* t0 = ts[0];
        if (t0.type == XTTokenVoid && ts.count == 1)
            continue;
        if (t0.type == XTTokenIdentifier && [t0.value isEqualToString:@"block"])
            {
            NSUInteger q = 1;
            while (q < ts.count && ts[q].type != XTTokenLParen)
                q++;
            if (g + 1 != groups.count || q >= ts.count || ts[q - 1].type != XTTokenVoid)
                {
                [self.diagnostics emitError:[NSString stringWithFormat:@"'%@': an :ipc method's reply block comes last and returns void", name]
                                         at:at.location];
                return nil;
                }
            NSMutableArray<XTToken*>* inner = [NSMutableArray array];
            for (NSUInteger k = q + 1; k + 1 < ts.count; k++)
                [inner addObject:ts[k]];
            NSMutableArray* rg = [NSMutableArray array];
            NSMutableArray* c1 = [NSMutableArray array];
            NSUInteger d = 0;
            for (XTToken* t in inner)
                {
                XTTokenType ty = t.type;
                if (d == 0 && ty == XTTokenComma)
                    {
                    [rg addObject:c1];
                    c1 = [NSMutableArray array];
                    continue;
                    }
                if (ty == XTTokenLParen || ty == XTTokenLess) d++;
                if (ty == XTTokenRParen || ty == XTTokenGreater) d--;
                [c1 addObject:t];
                }
            if (c1.count)
                [rg addObject:c1];
            BOOL endsWithError = rg.count > 0 && [[self ipcParam:rg.lastObject][0] isEqualToString:@"Error*"];
            if (!endsWithError)
                {
                [self.diagnostics emitError:[NSString stringWithFormat:@"'%@': an :ipc method's reply block ends with `Error* e`", name]
                                         at:at.location];
                return nil;
                }
            for (NSUInteger k = 0; k + 1 < rg.count; k++)
                {
                NSArray<NSString*>* pr = [self ipcParam:rg[k]];
                if (pr[1].length == 0 || [pr[1] isEqualToString:@"error"])
                    {
                    [self.diagnostics emitError:[NSString stringWithFormat:@"'%@': each reply parameter needs a name, and not 'error'", name]
                                             at:at.location];
                    return nil;
                    }
                if (![self ipcKind:pr[0]])
                    {
                    if ([pr[0] hasPrefix:@"secret:"])
                        [self.diagnostics emitError:[NSString stringWithFormat:@"'%@': `secret:` on an :ipc reply parameter is for Data* (other secrets are not carried yet), not '%@'", name, pr[0]]
                                                 at:at.location];
                    else
                    [self.diagnostics emitError:[NSString stringWithFormat:@"'%@': a reply parameter of an :ipc method must be a scalar, bool, an enum or a class pointer, not '%@'", name, pr[0]]
                                             at:at.location];
                    return nil;
                    }
                [reply addObject:pr];
                }
            hasReply = YES;
            continue;
            }
        NSArray<NSString*>* pr = [self ipcParam:ts];
        if (![self ipcKind:pr[0]])
            {
            if ([pr[0] hasPrefix:@"secret:"])
                [self.diagnostics emitError:[NSString stringWithFormat:@"'%@': `secret:` on an :ipc parameter is for Data* (other secrets are not carried yet), not '%@'", name, pr[0]]
                                         at:at.location];
            else
            [self.diagnostics emitError:[NSString stringWithFormat:@"'%@': a parameter of an :ipc method must be a scalar, bool, an enum or a class pointer, not '%@'", name, pr[0]]
                                     at:at.location];
            return nil;
            }
        [params addObject:pr];
        }
    return @[ name, params, @(hasReply ? 1 : 0), reply ];
    }

- (nullable NSString*)ipcKind:(NSString*)t
    {
    static NSDictionary* scal;
    if (!scal)
        scal = @{ @"i8": @"I8", @"u8": @"U8", @"i16": @"I16", @"u16": @"U16", @"i32": @"I32", @"u32": @"U32",
                  @"i64": @"I64", @"u64": @"U64", @"bool": @"Bool", @"float": @"Float", @"double": @"Double" };
    if (scal[t])
        return scal[t];
    // `secret: Data*` (#1605): written with encodeSecret, read with
    // decodeSecret. Other secrets are not carried yet.
    if ([t hasPrefix:@"secret:"])
        return [[t substringFromIndex:7] isEqualToString:@"Data*"] ? @"secret" : nil;
    NSString* k = self.declKinds[t];
    if ([k isEqualToString:@"enum"])
        return @"enum";
    NSUInteger n = t.length;
    if (n < 2 || [t characterAtIndex:n - 1] != '*' || [t characterAtIndex:n - 2] == '*')
        return nil;
    NSString* base = [t substringToIndex:n - 1];
    if (k)
        return nil;
    NSRange lt = [base rangeOfString:@"<"];
    NSString* cls = lt.location == NSNotFound ? base : [base substringToIndex:lt.location];
    if ([cls isEqualToString:@"Error"] || [cls isEqualToString:@"pointer"] || [cls isEqualToString:@"void"] || [cls isEqualToString:@"u8"])
        return nil;
    if (![self.typeTable isTypeName:cls])
        return nil;
    return @"class";
    }

+ (NSArray<NSString*>*)ipcClasses:(NSString*)t
    {
    NSString* base = [t substringToIndex:t.length - 1];
    NSMutableArray<NSString*>* out = [NSMutableArray array];
    NSMutableString* cur = [NSMutableString string];
    for (NSUInteger i = 0; i < base.length; i++)
        {
        unichar c = [base characterAtIndex:i];
        if (c == '<' || c == '>' || c == ',' || c == '*' || c == ' ')
            {
            if (cur.length && ![out containsObject:cur])
                [out addObject:[cur copy]];
            cur = [NSMutableString string];
            continue;
            }
        [cur appendFormat:@"%C", c];
        }
    if (cur.length && ![out containsObject:cur])
        [out addObject:[cur copy]];
    return out;
    }

+ (BOOL)ipcValueClass:(NSString*)c
    {
    return [@[ @"String", @"Number", @"Data", @"Array", @"Map", @"Set", @"IPCError", @"SharedBuffer" ] containsObject:c];
    }

- (NSString*)ipcEncode:(NSString*)t field:(NSString*)field key:(NSString*)key
    {
    NSString* k = [self ipcKind:t];
    NSMutableString* out = [NSMutableString string];
    if ([k isEqualToString:@"secret"])
        [out appendFormat:@"__c.encodeSecret(%@, \"%@\");", field, key];
    else if ([k isEqualToString:@"class"])
        {
        NSArray* cs = [XTParser ipcClasses:t];
        if (![XTParser ipcValueClass:cs[0]])
            [out appendFormat:@"IPCInterface.secure(%@); ", field];
        [out appendFormat:@"__c.encodeObject((Object*)%@, \"%@\");", field, key];
        }
    else if ([k isEqualToString:@"enum"])
        [out appendFormat:@"__c.encodeI32((i32)%@, \"%@\");", field, key];
    else
        [out appendFormat:@"__c.encode%@(%@, \"%@\");", k, field, key];
    return out;
    }

- (NSString*)ipcDecode:(NSString*)t field:(NSString*)field key:(NSString*)key
    {
    NSString* k = [self ipcKind:t];
    NSMutableString* out = [NSMutableString string];
    if ([k isEqualToString:@"secret"])
        [out appendFormat:@"%@ = __c.decodeSecret(\"%@\");", field, key];
    else if ([k isEqualToString:@"class"])
        {
        NSArray* cs = [XTParser ipcClasses:t];
        if (cs.count == 1)
            [out appendFormat:@"%@ = (%@ ?)__c.decodeObjectOfClass(\"%@\", \"%@\");", field, t, key, cs[0]];
        else
            {
            [out appendString:@"{ Set* __s = new Set();"];
            for (NSString* c in cs)
                [out appendFormat:@" __s.add((Hashable*)String.withCString(\"%@\"));", c];
            [out appendFormat:@" %@ = (%@ ?)__c.decodeObjectOfClasses(\"%@\", __s); }", field, t, key];
            }
        }
    else if ([k isEqualToString:@"enum"])
        [out appendFormat:@"%@ = (%@)__c.decodeI32(\"%@\");", field, t, key];
    else
        [out appendFormat:@"%@ = __c.decode%@(\"%@\");", field, k, key];
    return out;
    }

- (NSString*)ipcZero:(NSString*)t
    {
    NSString* k = [self ipcKind:t];
    if ([k isEqualToString:@"class"] || [k isEqualToString:@"secret"]) return @"nil";
    if ([k isEqualToString:@"Bool"]) return @"false";
    return [NSString stringWithFormat:@"(%@)0", t];
    }

+ (NSString*)ipcHash:(NSString*)s
    {
    const char* b = s.UTF8String;
    uint64_t h = 0xCBF29CE484222325ull;
    for (size_t i = 0; b[i]; i++)
        h = (h ^ (uint8_t)b[i]) * 0x00000100000001B3ull;
    return [NSString stringWithFormat:@"%016llx", (unsigned long long)h];
    }

- (NSString*)ipcSourceFor:(NSString*)P major:(NSString*)major minor:(NSString*)minor methods:(NSArray*)methods
    {
    NSMutableString* src = [NSMutableString string];
    NSString* pn = P;
    for (NSUInteger k = 0; k < methods.count; k++)
        {
        NSArray* m = methods[k];
        NSString* mn = m[0];
        NSArray* params = m[1];
        BOOL hasReply = [m[2] integerValue] != 0;
        NSArray* reply = m[3];
        [src appendFormat:@"class _XtIPC_%@_%@_Args <SecureCodable>\n{\n", pn, mn];
        for (NSUInteger i = 0; i < params.count; i++)
            [src appendFormat:@"%@ a%lu;\n", params[i][0], (unsigned long)i];
        [src appendString:@"void encodeWithCoder(Coder* __c) {"];
        for (NSUInteger i = 0; i < params.count; i++)
            [src appendFormat:@" %@", [self ipcEncode:params[i][0] field:[NSString stringWithFormat:@"a%lu", (unsigned long)i]
                                                  key:[NSString stringWithFormat:@"%lu", (unsigned long)i]]];
        [src appendString:@" }\nvoid initWithCoder(Coder* __c) {"];
        for (NSUInteger i = 0; i < params.count; i++)
            [src appendFormat:@" %@", [self ipcDecode:params[i][0] field:[NSString stringWithFormat:@"a%lu", (unsigned long)i]
                                                  key:[NSString stringWithFormat:@"%lu", (unsigned long)i]]];
        [src appendString:@" }\n}\n"];
        if (hasReply)
            {
            [src appendFormat:@"class %@_%@Reply <SecureCodable>\n{\n", pn, mn];
            for (NSArray* r in reply)
                [src appendFormat:@"%@ %@;\n", r[0], r[1]];
            [src appendString:@"Error* error;\nvoid encodeWithCoder(Coder* __c) {"];
            for (NSArray* r in reply)
                [src appendFormat:@" %@", [self ipcEncode:r[0] field:r[1] key:r[1]]];
            [src appendString:@" __c.encodeObject((Object*)IPCError.from(error), \"error\"); }\nvoid initWithCoder(Coder* __c) {"];
            for (NSArray* r in reply)
                [src appendFormat:@" %@", [self ipcDecode:r[0] field:r[1] key:r[1]]];
            [src appendString:@" error = (Error*)(IPCError* ?)__c.decodeObjectOfClass(\"error\", \"IPCError\"); }\n}\n"];
            }
        }
    [src appendFormat:@"class _XtIPC_%@_Proxy : IPCProxy <%@>\n{\n", pn, pn];
    for (NSUInteger k = 0; k < methods.count; k++)
        {
        NSArray* m = methods[k];
        NSString* mn = m[0];
        NSArray* params = m[1];
        BOOL hasReply = [m[2] integerValue] != 0;
        NSArray* reply = m[3];
        NSMutableString* plist = [NSMutableString string];
        NSMutableString* fill = [NSMutableString string];
        for (NSUInteger i = 0; i < params.count; i++)
            {
            if (i > 0) [plist appendString:@", "];
            [plist appendFormat:@"%@ __a%lu", params[i][0], (unsigned long)i];
            [fill appendFormat:@" __x.a%lu = __a%lu;", (unsigned long)i, (unsigned long)i];
            }
        NSMutableString* rlist = [NSMutableString string];
        NSMutableString* rzero = [NSMutableString string];
        NSMutableString* rvals = [NSMutableString string];
        for (NSArray* r in reply)
            {
            [rlist appendFormat:@"%@ %@, ", r[0], r[1]];
            [rzero appendFormat:@"%@, ", [self ipcZero:r[0]]];
            [rvals appendFormat:@"__r.%@, ", r[1]];
            }
        NSString* sep = params.count > 0 ? @", " : @"";
        if (!hasReply)
            {
            [src appendFormat:@"void %@(%@)\n{ _XtIPC_%@_%@_Args* __x = new _XtIPC_%@_%@_Args();%@ _post((u32)%lu, (Object*)__x); }\n",
                              mn, params.count > 0 ? plist : @"void", pn, mn, pn, mn, fill, (unsigned long)k];
            continue;
            }
        [src appendFormat:@"void %@(%@%@block __reply void(%@Error* e))\n{\n", mn, plist, sep, rlist];
        [src appendFormat:@"_XtIPC_%@_%@_Args* __x = new _XtIPC_%@_%@_Args();%@\n", pn, mn, pn, mn, fill];
        [src appendFormat:@"_call((u32)%lu, (Object*)__x, block void(Data* __p, Error* __e) {\n", (unsigned long)k];
        [src appendFormat:@"IPCPending* __q = new IPCPending();\nif (__e != nil) { __reply(%@__e); return; }\n", rzero];
        [src appendFormat:@"%@_%@Reply* __r = (%@_%@Reply* ?)IPCProxy._decode(__p, \"%@_%@Reply\", __q);\n", pn, mn, pn, mn, pn, mn];
        [src appendFormat:@"if (__r == nil) { __reply(%@__q.error); return; }\n__reply(%@__r.error);\n});\n}\n", rzero, rvals];
        [src appendFormat:@"%@_%@Reply* %@Wait(%@%@u32 __timeoutMs)\n{\n", pn, mn, mn, plist, sep];
        [src appendFormat:@"_XtIPC_%@_%@_Args* __x = new _XtIPC_%@_%@_Args();%@\n", pn, mn, pn, mn, fill];
        [src appendFormat:@"IPCPending* __q = _wait((u32)%lu, (Object*)__x, __timeoutMs);\n", (unsigned long)k];
        [src appendFormat:@"%@_%@Reply* __r = (%@_%@Reply* ?)IPCProxy._decode(__q.result, \"%@_%@Reply\", __q);\n", pn, mn, pn, mn, pn, mn];
        [src appendFormat:@"if (__r == nil) { __r = new %@_%@Reply(); __r.error = __q.error; }\nreturn __r;\n}\n", pn, mn];
        }
    [src appendString:@"}\n"];
    [src appendFormat:@"IPCProxy* _XtIPC_%@_make(IPCConnection* __c) { _XtIPC_%@_Proxy* __p = new _XtIPC_%@_Proxy(); __p._conn = __c; return (IPCProxy*)__p; }\n", pn, pn, pn];
    [src appendFormat:@"void _XtIPC_%@_dispatch(Object* __impl, u32 __m, Data* __payload, IPCReplier* __rep)\n{\n%@* __v = (%@*)__impl;\n", pn, pn, pn];
    for (NSUInteger k = 0; k < methods.count; k++)
        {
        NSArray* m = methods[k];
        NSString* mn = m[0];
        NSArray* params = m[1];
        BOOL hasReply = [m[2] integerValue] != 0;
        NSArray* reply = m[3];
        NSMutableString* args = [NSMutableString string];
        for (NSUInteger i = 0; i < params.count; i++)
            {
            if (i > 0) [args appendString:@", "];
            [args appendFormat:@"__x.a%lu", (unsigned long)i];
            }
        [src appendFormat:@"if (__m == (u32)%lu) {\n_XtIPC_%@_%@_Args* __x = (_XtIPC_%@_%@_Args* ?)IPCProxy._args(__payload, \"_XtIPC_%@_%@_Args\", __rep);\nif (__x == nil) return;\n",
                          (unsigned long)k, pn, mn, pn, mn, pn, mn];
        if (!hasReply)
            {
            [src appendFormat:@"__v.%@(%@);\nreturn;\n}\n", mn, args];
            continue;
            }
        NSMutableString* rlist = [NSMutableString string];
        NSMutableString* rset = [NSMutableString string];
        for (NSArray* r in reply)
            {
            [rlist appendFormat:@"%@ %@, ", r[0], r[1]];
            [rset appendFormat:@" __r.%@ = %@;", r[1], r[1]];
            }
        [src appendFormat:@"__v.%@(%@%@block void(%@Error* __e) { %@_%@Reply* __r = new %@_%@Reply();%@ __r.error = __e; __rep.send((Object*)__r); });\nreturn;\n}\n",
                          mn, args, params.count > 0 ? @", " : @"", rlist, pn, mn, pn, mn, rset];
        }
    [src appendString:@"__rep.fail(IPCError.withC(IPCError.unsupportedMethod(), \"IPC: no such method\"));\n}\n"];
    [src appendFormat:@"class _XtP_%@\n{\nstatic IPCInterface* ipc(void)\n{\nIPCInterface* __i = IPCInterface.make(\"%@\", (u32)%@, (u32)%@);\n",
                      pn, pn, major, minor];
    for (NSArray* m in methods)
        {
        NSMutableString* canon = [NSMutableString stringWithFormat:@"%@(", m[0]];
        NSArray* params = m[1];
        for (NSUInteger i = 0; i < params.count; i++)
            {
            if (i > 0) [canon appendString:@","];
            [canon appendString:params[i][0]];
            }
        [canon appendString:@")->("];
        NSArray* reply = m[3];
        for (NSUInteger i = 0; i < reply.count; i++)
            {
            if (i > 0) [canon appendString:@","];
            [canon appendString:reply[i][0]];
            }
        [canon appendString:[m[2] integerValue] != 0 ? @")" : @")!"];
        [src appendFormat:@"__i.method(\"%@\", \"%@\");\n", m[0], [XTParser ipcHash:canon]];
        }
    [src appendFormat:@"__i.makeProxy = &_XtIPC_%@_make;\n__i.dispatch = &_XtIPC_%@_dispatch;\nreturn __i;\n}\n", pn, pn];
    [src appendFormat:@"static _XtIPC_%@_Proxy* connect(String* __name, IPCRequirement* __worker) { return (_XtIPC_%@_Proxy*)IPC.connect(__name, _XtP_%@.ipc(), __worker); }\n", pn, pn, pn];
    [src appendFormat:@"static void serve(String* __name, %@* __impl, IPCRequirement* __clients) { IPC.serve(__name, _XtP_%@.ipc(), (Object*)__impl, __clients); }\n}\n", pn, pn];
    return src;
    }

// The generated classes are types from here on: a program names the proxy
// and the reply records after the protocol, before the parse reaches their
// declarations at the end of the stream. As the port's ipcRegister.
- (void)ipcRegister:(NSString*)P methods:(NSArray*)methods
    {
    NSMutableArray<NSString*>* names = [NSMutableArray arrayWithObjects:[NSString stringWithFormat:@"_XtIPC_%@_Proxy", P],
                                                                        [NSString stringWithFormat:@"_XtP_%@", P], nil];
    for (NSArray* m in methods)
        {
        [names addObject:[NSString stringWithFormat:@"_XtIPC_%@_%@_Args", P, m[0]]];
        if ([m[2] integerValue] != 0)
            [names addObject:[NSString stringWithFormat:@"%@_%@Reply", P, m[0]]];
        }
    for (NSString* n in names)
        if (![self.typeTable typeForName:n])
            [self.typeTable registerType:[[XTType alloc] initWithKind:XTTypeKindClass displayName:n] forName:n];
    }

// Lex `src` and put its tokens before the end of the stream, where the main
// parse reaches them as ordinary declarations.
- (void)appendSource:(NSString*)src file:(NSString*)file
    {
    NSMutableArray<XTToken*>* toks = (NSMutableArray<XTToken*>*)self.tokens;
    XTLexer* lexer = [[XTLexer alloc] initWithSource:src filename:file diagnostics:self.diagnostics];
    NSArray<XTToken*>* more = [lexer tokenise];
    NSUInteger at = toks.count - 1;
    for (NSUInteger k = 0; k + 1 < more.count; k++)
        [toks insertObject:more[k] atIndex:at++];
    }

@end
