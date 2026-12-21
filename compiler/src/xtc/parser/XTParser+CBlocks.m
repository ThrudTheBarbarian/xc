#import "XTParser+Private.h"
#import "XTLexer.h"

/****************************************************************************\
|* `cblock` — a C function's parameter that takes a block of the Blocks ABI
|* (private:docs/Design/c-blocks.md). Entirely parse-time, like blocks:
|*
|*     void dispatch_async(pointer q, cblock work void(void));
|*     dispatch_async(q, block void(void) { ... });
|*
|* The declaration's parameter becomes `pointer work` (what C sees), and each
|* call's argument becomes `__xt_cbwrap_<sig>(arg).lit()`. The wrapper and the
|* trampoline it points the block's invoke at are queued once per signature at
|* the end of the token stream, where the main parse reaches them as ordinary
|* functions. Mirrored in the port's Parser.xc (cblkAhead, cblkRewrite,
|* cblkSplice), text for text.
\****************************************************************************/
@implementation XTParser (CBlocks)

- (BOOL)cblkAhead
    {
    XTToken* cur = [self currentToken];
    if (cur.type != XTTokenIdentifier || ![cur.value isEqualToString:@"cblock"])
        return NO;
    XTToken* t1 = [self peekToken:1];
    if (t1.isTypeKeyword || t1.type == XTTokenVoid || [self.typeTable isTypeName:t1.value])
        return YES;
    if (t1.type != XTTokenIdentifier)
        return NO;
    XTToken* t2 = [self peekToken:2];
    return t2.isTypeKeyword || t2.type == XTTokenVoid || [self.typeTable isTypeName:t2.value];
    }

// The Objective-C type encoding of a type a C block's signature may carry, or
// nil when it may not: the scalars, bool, `pointer` and raw pointers (`void`
// only as the return).
static NSString* _Nullable cblkEncoding(NSString* t, BOOL isRet)
    {
    if ([t hasSuffix:@"*"])
        {
        NSUInteger n = t.length;
        while (n > 0 && [t characterAtIndex:n - 1] == '*')
            n--;
        NSString* b = [t substringToIndex:n];
        if ([b isEqualToString:@"void"] || cblkEncoding(b, NO))
            return @"^v";
        return nil;
        }
    if ([t isEqualToString:@"pointer"] || [t isEqualToString:@"string"]) return @"^v";
    if ([t isEqualToString:@"void"]) return isRet ? @"v" : nil;
    static NSDictionary* map;
    if (!map)
        map = @{ @"bool": @"B", @"i8": @"c", @"u8": @"C", @"i16": @"s", @"u16": @"S",
                 @"i32": @"i", @"u32": @"I", @"i64": @"q", @"u64": @"Q",
                 @"float": @"f", @"double": @"d" };
    return map[t];
    }

- (XTToken*)cblkTok:(XTTokenType)type value:(NSString*)value at:(XTToken*)at
    {
    return [[XTToken alloc] initWithType:type value:value location:at.location];
    }

- (void)cblkRewriteAt:(NSUInteger)index
    {
    NSMutableArray<XTToken*>* toks = (NSMutableArray<XTToken*>*)self.tokens;
    XTToken* kw = [self currentToken];
    NSUInteger i = self.pos + 1;
    NSString* pname = nil;
    XTToken* t1 = toks[i];
    if (t1.type == XTTokenIdentifier && ![self.typeTable isTypeName:t1.value] && !t1.isTypeKeyword)
        {
        pname = t1.value;
        i++;
        }
    NSMutableString* ret = [NSMutableString string];
    while (i < toks.count && toks[i].type != XTTokenLParen && toks[i].type != XTTokenEOF)
        {
        [ret appendString:toks[i].value];
        i++;
        }
    if (i >= toks.count || toks[i].type != XTTokenLParen)
        {
        [self.diagnostics emitError:@"a cblock needs a signature: `cblock name RET(params)`" at:kw.location];
        return;
        }
    i++;
    NSMutableArray<NSArray<XTToken*>*>* groups = [NSMutableArray array];
    NSMutableArray<XTToken*>* cur1 = [NSMutableArray array];
    NSUInteger depth = 0;
    while (i < toks.count)
        {
        XTToken* t = toks[i];
        XTTokenType ty = t.type;
        if (ty == XTTokenEOF)
            break;
        if (depth == 0 && (ty == XTTokenRParen || ty == XTTokenComma))
            {
            if (cur1.count)
                [groups addObject:cur1];
            cur1 = [NSMutableArray array];
            i++;
            if (ty == XTTokenRParen)
                break;
            continue;
            }
        if (ty == XTTokenLParen || ty == XTTokenLBracket || ty == XTTokenLBrace) depth++;
        if (ty == XTTokenRParen || ty == XTTokenRBracket || ty == XTTokenRBrace) depth--;
        [cur1 addObject:t];
        i++;
        }
    NSUInteger end = i;
    NSMutableArray<NSString*>* ptypes = [NSMutableArray array];
    for (NSArray<XTToken*>* ts in groups)
        {
        NSUInteger n = ts.count;
        XTToken* last = ts[n - 1];
        if (n >= 2 && last.type == XTTokenIdentifier && ![self.typeTable isTypeName:last.value])
            n--;
        NSMutableString* t = [NSMutableString string];
        for (NSUInteger m = 0; m < n; m++)
            [t appendString:ts[m].value];
        if (groups.count == 1 && [t isEqualToString:@"void"])
            break;
        [ptypes addObject:t];
        }
    // A refused signature is still rewritten, so the parse goes on with one
    // error rather than a cascade about the leftover header.
    BOOL bad = NO;
    if (!cblkEncoding(ret, YES))
        {
        [self.diagnostics emitError:[NSString stringWithFormat:@"a cblock may return void, a scalar, bool or a pointer, not '%@'", ret]
                                 at:self.currentToken.location];
        bad = YES;
        }
    for (NSString* t in ptypes)
        if (!bad && !cblkEncoding(t, NO))
            {
            [self.diagnostics emitError:[NSString stringWithFormat:@"a cblock parameter may be a scalar, bool or a pointer, not '%@'", t]
                                     at:self.currentToken.location];
            bad = YES;
            }
    if (!bad && ![self.typeTable isTypeName:@"CBlock"])
        {
        [self.diagnostics emitError:@"cblock needs the CBlock class: #import \"CBlock.xc\"" at:self.currentToken.location];
        bad = YES;
        }
    if (bad)
        {
        [self cblkReplaceHeader:kw name:pname end:end];
        return;
        }
    NSMutableString* sig = [NSMutableString stringWithFormat:@"%@(", ret];
    NSMutableString* plist = [NSMutableString string];
    NSMutableString* encArgs = [NSMutableString string];
    NSUInteger off = 8;
    for (NSUInteger k = 0; k < ptypes.count; k++)
        {
        if (k > 0)
            {
            [sig appendString:@","];
            [plist appendString:@", "];
            }
        [sig appendString:ptypes[k]];
        [plist appendString:ptypes[k]];
        NSString* e = cblkEncoding(ptypes[k], NO);
        [encArgs appendFormat:@"%@%lu", e, (unsigned long)off];
        unichar c0 = [e characterAtIndex:0];
        off += (c0 == '^' || c0 == 'q' || c0 == 'Q' || c0 == 'd') ? 8 : 4;
        }
    [sig appendString:@")"];
    const char* sb = sig.UTF8String;
    uint32_t h = 0x811C9DC5u;
    for (size_t k = 0; sb[k]; k++)
        h = (h ^ (uint8_t)sb[k]) * 0x01000193u;
    NSString* hx = [NSString stringWithFormat:@"%08x", h];
    if (!self.cblkSigs)
        self.cblkSigs = [NSMutableSet set];
    if (![self.cblkSigs containsObject:hx])
        {
        [self.cblkSigs addObject:hx];
        NSString* enc = [NSString stringWithFormat:@"%@%lu@?0%@", cblkEncoding(ret, YES), (unsigned long)off, encArgs];
        NSString* hdr = ptypes.count == 0 ? @"void" : plist;
        BOOL isVoid = [ret isEqualToString:@"void"];
        NSMutableString* src = [NSMutableString stringWithFormat:@"%@ __xt_cbinv_%@(pointer lit", ret, hx];
        NSMutableString* args = [NSMutableString string];
        for (NSUInteger k = 0; k < ptypes.count; k++)
            {
            [src appendFormat:@", %@ a%lu", ptypes[k], (unsigned long)k];
            if (k > 0)
                [args appendString:@", "];
            [args appendFormat:@"a%lu", (unsigned long)k];
            }
        [src appendFormat:@") { block b %@(%@) = (block %@(%@))(Object*)((pointer*)lit)[4]; %@b(%@); }\n",
                          ret, hdr, ret, hdr, isVoid ? @"" : @"return ", args];
        [src appendFormat:@"CBlock* __xt_cbwrap_%@(block b %@(%@)) { return CBlock.make((Object*)b, (pointer)(&__xt_cbinv_%@), \"%@\"); }\n",
                          hx, ret, hdr, hx, enc];
        XTLexer* lexer = [[XTLexer alloc] initWithSource:src filename:@"<cblock>" diagnostics:self.diagnostics];
        NSArray<XTToken*>* more = [lexer tokenise];
        NSUInteger at = toks.count - 1;   // before EOF
        for (NSUInteger k = 0; k + 1 < more.count; k++)
            [toks insertObject:more[k] atIndex:at++];
        }
    [self cblkReplaceHeader:kw name:pname end:end];
    if (!self.cblkPending)
        self.cblkPending = [NSMutableArray array];
    [self.cblkPending addObject:@[ @(index), hx ]];
    }

// The C side's view of the header at the cursor: `pointer [name]`.
- (void)cblkReplaceHeader:(XTToken*)kw name:(nullable NSString*)pname end:(NSUInteger)end
    {
    NSMutableArray<XTToken*>* toks = (NSMutableArray<XTToken*>*)self.tokens;
    [toks removeObjectsInRange:NSMakeRange(self.pos, end - self.pos)];
    [toks insertObject:[self cblkTok:XTTokenPointer value:@"pointer" at:kw] atIndex:self.pos];
    if (pname)
        [toks insertObject:[self cblkTok:XTTokenIdentifier value:pname at:kw] atIndex:self.pos + 1];
    }

- (void)cblkFinishFunction:(NSString*)name hasBody:(BOOL)hasBody
    {
    if (!self.cblkPending.count)
        return;
    if (hasBody)
        [self.diagnostics emitError:[NSString stringWithFormat:@"a cblock parameter is for a C function, and '%@' has a body: take a block instead", name]
                                 at:self.currentToken.location];
    else
        {
        if (!self.cblkFns)
            self.cblkFns = [NSMutableDictionary dictionary];
        self.cblkFns[name] = [self.cblkPending copy];
        }
    self.cblkPending = [NSMutableArray array];
    }

- (void)cblkSplice
    {
    if (!self.cblkFns.count || self.pos < 2)
        return;
    NSMutableArray<XTToken*>* toks = (NSMutableArray<XTToken*>*)self.tokens;
    XTToken* lp = toks[self.pos - 1];
    XTToken* fn = toks[self.pos - 2];
    if (lp.type != XTTokenLParen || fn.type != XTTokenIdentifier)
        return;
    if (self.pos >= 3)
        {
        XTTokenType pt = toks[self.pos - 3].type;
        if (pt == XTTokenDot || pt == XTTokenArrow)
            return;
        }
    NSArray* want = self.cblkFns[fn.value];
    if (!want)
        return;
    NSMutableArray<NSNumber*>* starts = [NSMutableArray array];
    NSMutableArray<NSNumber*>* ends = [NSMutableArray array];
    NSUInteger i = self.pos, s = i, depth = 0;
    while (i < toks.count)
        {
        XTTokenType ty = toks[i].type;
        if (ty == XTTokenEOF)
            break;
        if (depth == 0 && (ty == XTTokenRParen || ty == XTTokenComma))
            {
            [starts addObject:@(s)];
            [ends addObject:@(i)];
            if (ty == XTTokenRParen)
                break;
            s = i + 1;
            }
        else if (ty == XTTokenLParen || ty == XTTokenLBracket || ty == XTTokenLBrace)
            depth++;
        else if (ty == XTTokenRParen || ty == XTTokenRBracket || ty == XTTokenRBrace)
            depth--;
        i++;
        }
    for (NSUInteger w = want.count; w > 0; w--)
        {
        NSArray* e = want[w - 1];
        NSUInteger idx = [e[0] unsignedIntegerValue];
        if (idx >= starts.count)
            continue;
        NSUInteger a = starts[idx].unsignedIntegerValue, b = ends[idx].unsignedIntegerValue;
        if (b <= a)
            continue;
        XTToken* first = toks[a];
        if ([first.value hasPrefix:@"__xt_cbwrap_"])
            continue;
        if (b == a + 1 && ([first.value isEqualToString:@"0"] || [first.value isEqualToString:@"nil"] || [first.value isEqualToString:@"null"]))
            continue;
        XTToken* lastTok = toks[b - 1];
        [toks insertObject:[self cblkTok:XTTokenRParen value:@")" at:lastTok] atIndex:b];
        [toks insertObject:[self cblkTok:XTTokenLParen value:@"(" at:lastTok] atIndex:b];
        [toks insertObject:[self cblkTok:XTTokenIdentifier value:@"lit" at:lastTok] atIndex:b];
        [toks insertObject:[self cblkTok:XTTokenDot value:@"." at:lastTok] atIndex:b];
        [toks insertObject:[self cblkTok:XTTokenRParen value:@")" at:lastTok] atIndex:b];
        [toks insertObject:[self cblkTok:XTTokenLParen value:@"(" at:first] atIndex:a];
        [toks insertObject:[self cblkTok:XTTokenIdentifier value:[@"__xt_cbwrap_" stringByAppendingString:e[1]] at:first] atIndex:a];
        }
    }

@end
