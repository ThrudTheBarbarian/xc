//
//  XTParser+TensorRegions.m
//  xcc
//
//  An element-wise tensor statement written at its site as a region (#2116).
//  Sema, when optimising, names the statements (tensorRegions: file, line,
//  column and the kernel's signature); at such a statement the parse reads
//  it as usual, finds its operands by walking its value alongside the
//  signature (the signature is the value's tree in prefix order), and
//  writes in its place:
//
//    { DC __rgd0 = <dest>; T0 __rg0 = <operand 0>; ...
//      <the result's dimensions and total>
//      if (<every operand contiguous, of the result's shape, not over a
//           destination's storage; each destination contiguous, with no
//           repeats; total >= 32768>)
//          { <pointers and offsets>; par tensor_region :goal(..)
//            { for (u64 i in 0..total) rb0[ro0 + i] = <the element>; } }
//      else
//          __tk_<hash>(__rgd0, __rg0, ..., "file:line"); }
//
//  Each operand is evaluated once, into its local, and the fallback is the
//  kernel the statement would have called, with the same locals. Named
//  statements in a row, of one rank and (after the first) reading only names
//  and literals, share one region: all their operands first, one test (the
//  same shape throughout, no operand over any destination's storage), one
//  loop with each statement's element in order, and the kernels in turn as
//  the fallback. A statement reading an earlier one's new tensor takes that
//  element, computed in the loop, rather than the buffer. A new tensor's
//  region is a decl list, so the tensor stays in the scope around it. The
//  text is lexed as the kernels' is (file `<tensor>`, so the par check takes
//  its items as independent) and parsed in place; the locals' initialisers
//  are the statements' own parsed operands. As the port.
//

#import "XTParser.h"
#import "XTParser+Private.h"
#import "XTLexer.h"
#import "XTToken.h"

@implementation XTParser (TensorRegions)

// The binary operator a signature token names (`+:f32`), or -1.
static NSInteger XTRBinaryOp(NSString* op)
    {
    NSDictionary<NSString*, NSNumber*>* ops = @{
        @"+" : @(XTBinaryOpAdd), @"-" : @(XTBinaryOpSub), @"*" : @(XTBinaryOpMul), @"/" : @(XTBinaryOpDiv), @"%" : @(XTBinaryOpMod),
        @"<" : @(XTBinaryOpLt), @"<=" : @(XTBinaryOpLe), @">" : @(XTBinaryOpGt), @">=" : @(XTBinaryOpGe), @"==" : @(XTBinaryOpEq),
        @"!=" : @(XTBinaryOpNeq)
    };
    NSNumber* n = ops[op];
    return n ? n.integerValue : -1;
    }

// Walks n alongside the signature's tokens from *pos, collecting the leaves
// (`t:` and `s:`, in order) into leaves. Whether the value is the
// signature's tree; a tree sema rewrote (a temporary fused into its reader,
// #2130) is not, and gets no region.
static BOOL XTRWalk(XTASTNode* n, NSArray<NSString*>* tk, NSUInteger* pos, NSMutableArray<XTASTNode*>* leaves)
    {
    if (!n || *pos >= tk.count)
        return NO;
    NSString* t = tk[(*pos)++];
    if ([t hasPrefix:@"t:"] || [t hasPrefix:@"s:"])
        {
        [leaves addObject:n];
        return YES;
        }
    // A name the expression reads twice: the same operand again.
    if ([t hasPrefix:@"u:"])
        return [n isKindOfClass:[XTIdentifierNode class]];
    NSArray<NSString*>* parts = [t componentsSeparatedByString:@":"];
    NSString* op = parts[0];
    if ([op isEqualToString:@"neg"])
        return [n isKindOfClass:[XTUnaryExprNode class]] && ((XTUnaryExprNode*)n).op == XTUnaryOpNeg &&
               XTRWalk(((XTUnaryExprNode*)n).operand, tk, pos, leaves);
    if ([op isEqualToString:@"cast"])
        return [n isKindOfClass:[XTCastExprNode class]] && XTRWalk(((XTCastExprNode*)n).operand, tk, pos, leaves);
    if ([op isEqualToString:@"fn"])
        {
        if (![n isKindOfClass:[XTMethodCallExprNode class]])
            return NO;
        XTMethodCallExprNode* m = (XTMethodCallExprNode*)n;
        if (![m.receiver isKindOfClass:[XTIdentifierNode class]] ||
            ![((XTIdentifierNode*)m.receiver).identName isEqualToString:@"Math"] || parts.count < 2 ||
            ![m.methodName isEqualToString:parts[1]])
            return NO;
        for (XTASTNode* a in m.arguments)
            if (!XTRWalk(a, tk, pos, leaves))
                return NO;
        return YES;
        }
    NSInteger b = XTRBinaryOp(op);
    if (b < 0 || ![n isKindOfClass:[XTBinaryExprNode class]] || (NSInteger)((XTBinaryExprNode*)n).op != b)
        return NO;
    XTBinaryExprNode* e = (XTBinaryExprNode*)n;
    return XTRWalk(e.left, tk, pos, leaves) && XTRWalk(e.right, tk, pos, leaves);
    }

// The region's site key: file, line and column.
static NSString* XTRKey(XTSourceLocation* at)
    {
    return [NSString stringWithFormat:@"%@\t%lu\t%lu", at.filename ?: @"", (unsigned long)at.line, (unsigned long)at.column];
    }

// The signature named for the statement starting here, or nil.
- (nullable NSString*)tensorRegionAt:(XTSourceLocation*)at
    {
    if (!self.tensorRegions.count || self.tensorRegionBusy || [self inTensorSource])
        return nil;
    if (!self.tensorRegionSites)
        {
        NSMutableDictionary<NSString*, NSString*>* m = [NSMutableDictionary dictionary];
        for (NSString* r in self.tensorRegions)
            {
            NSArray<NSString*>* f = [r componentsSeparatedByString:@"\t"];
            if (f.count == 4)
                m[[NSString stringWithFormat:@"%@\t%@\t%@", f[0], f[1], f[2]]] = f[3];
            }
        self.tensorRegionSites = m;
        }
    return self.tensorRegionSites[XTRKey(at)];
    }

// One statement of a region (#2116): its signature's parts, the statement's
// destination or declaration, its operands (the leaves) and its site. Nil
// when its value is not the signature's tree (a tree sema rewrote).
- (nullable NSDictionary*)tensorRegionItem:(XTASTNode*)st sig:(NSString*)sig at:(XTSourceLocation*)at
    {
    NSDictionary* parts = [XTParser tensorRegionParts:sig];
    if (!parts)
        return nil;
    NSArray<NSString*>* tk = [sig componentsSeparatedByString:@" "];
    BOOL set = [parts[@"set"] boolValue];
    XTASTNode* dest = nil;
    XTASTNode* value = nil;
    XTVariableDeclNode* decl = nil;
    NSUInteger pos = 1;
    NSMutableArray<XTASTNode*>* leaves = [NSMutableArray array];
    if ([st isKindOfClass:[XTVariableDeclNode class]])
        {
        decl = (XTVariableDeclNode*)st;
        if (set || !decl.initialiser)
            return nil;
        value = decl.initialiser;
        }
    else if ([st isKindOfClass:[XTExpressionStatementNode class]] &&
             [((XTExpressionStatementNode*)st).expression isKindOfClass:[XTAssignExprNode class]])
        {
        XTAssignExprNode* a = (XTAssignExprNode*)((XTExpressionStatementNode*)st).expression;
        if (!set)
            return nil;   // `d = X` rebinds d: left to the kernel for now
        dest = a.lhs;
        value = a.rhs;
        if (a.assignOp != XTAssignOpAssign)
            {
            // `d op= X` is `d op X`: the signature's first node is the op,
            // with `d` on its left.
            if (tk.count < 3 || ![tk[2] isEqualToString:@"d"])
                return nil;
            pos = 3;
            }
        }
    else
        return nil;
    if (!XTRWalk(value, tk, &pos, leaves) || pos != tk.count)
        return nil;
    if (leaves.count != [parts[@"kind"] count])
        return nil;
    NSMutableDictionary* item = [@{ @"parts" : parts, @"sig" : sig, @"at" : at, @"leaves" : leaves } mutableCopy];
    if (dest)
        item[@"dest"] = dest;
    if (decl)
        item[@"decl"] = decl;
    return item;
    }

// The statement at the current token, as a region when it is one, joined
// with the named statements right after it (step 2); else the statement as
// parsed. Nil only when the signature is not one a region takes.
- (nullable XTASTNode*)parseTensorRegion:(NSString*)sig join:(BOOL)join
    {
    if (![XTParser tensorRegionParts:sig])
        return nil;
    NSMutableArray<NSDictionary*>* items = [NSMutableArray array];
    NSMutableArray<XTASTNode*>* after = [NSMutableArray array];
    NSString* next = sig;
    NSUInteger runEnd = self.pos;
    while (next)
        {
        XTSourceLocation* at = [self currentLocation];
        self.tensorRegionBusy = YES;
        XTASTNode* st = [self parseStatement];
        self.tensorRegionBusy = NO;
        if (!st)
            break;
        NSDictionary* item = [self tensorRegionItem:st sig:next at:at];
        if (!item)
            {
            [after addObject:st];
            break;
            }
        // Joined only when it can share the first one's loop (the same rank)
        // and its operands can be read before the statements ahead of it run:
        // names and literals. Else it is a region of its own, after the run.
        if (items.count && ![self tensorRegionJoins:item first:items[0]])
            {
            [after addObject:[self tensorRegionBuild:@[ item ]]];
            break;
            }
        [items addObject:item];
        runEnd = self.pos;
        // Only a list's statement joins the next: a braceless body's next
        // statement is outside the body.
        next = join ? [self tensorRegionAt:[self currentLocation]] : nil;
        }
    if (!items.count)
        return after.firstObject;
    // A new tensor a later statement of the run reads, named nowhere after
    // the run in its block, is dead once the loop has read each element:
    // the shared loop keeps its elements in a local and neither stores nor
    // makes it (#2116 step 4); the fallback still does, for the kernels.
    if (items.count > 1)
        for (NSUInteger j = 0; j + 1 < items.count; j++)
            {
            XTVariableDeclNode* d = items[j][@"decl"];
            if (!d)
                continue;
            BOOL read = NO;
            for (NSUInteger q = j + 1; q < items.count && !read; q++)
                for (XTASTNode* leaf in items[q][@"leaves"])
                    if ([leaf isKindOfClass:[XTIdentifierNode class]] && [((XTIdentifierNode*)leaf).identName isEqualToString:d.varName])
                        read = YES;
            if (read && ![self tensorRegionNamed:d.varName from:runEnd])
                {
                NSMutableDictionary* m = [items[j] mutableCopy];
                m[@"dead"] = @YES;
                items[j] = m;
                }
            }
    XTBlockNode* region = [self tensorRegionBuild:items];
    if (!after.count)
        return region;
    // A statement read after the run that is not one: after it, in the same
    // scope.
    XTBlockNode* both = [[XTBlockNode alloc] initWithStatements:@[ region, after[0] ] location:region.location];
    both.isDeclList = YES;
    return both;
    }

// Whether name is a token from `from` to the end of the block the parse is
// in (the `}` that closes it). Any use counts, in any inner scope.
- (BOOL)tensorRegionNamed:(NSString*)name from:(NSUInteger)from
    {
    NSInteger depth = 0;
    for (NSUInteger i = from; i < self.tokens.count; i++)
        {
        XTToken* t = self.tokens[i];
        if (t.type == XTTokenLBrace)
            depth++;
        else if (t.type == XTTokenRBrace)
            {
            if (depth == 0)
                return NO;
            depth--;
            }
        else if (t.type == XTTokenIdentifier && [t.value isEqualToString:name])
            return YES;
        }
    return NO;
    }

// Whether item can join a run that starts with first: the same rank, and
// every operand a name or a literal (read before the earlier statements
// run, as the region reads every operand first).
- (BOOL)tensorRegionJoins:(NSDictionary*)item first:(NSDictionary*)first
    {
    if ([item[@"parts"][@"R"] integerValue] != [first[@"parts"][@"R"] integerValue])
        return NO;
    for (XTASTNode* leaf in item[@"leaves"])
        if (!([leaf isKindOfClass:[XTIdentifierNode class]] || [leaf isKindOfClass:[XTLiteralIntNode class]] ||
              [leaf isKindOfClass:[XTLiteralFloatNode class]]))
            return NO;
    return YES;
    }

// The region for the items (see the file's comment), each statement's
// names numbered by its place.
- (XTBlockNode*)tensorRegionBuild:(NSArray<NSDictionary*>*)items
    {
    XTSourceLocation* at = items[0][@"at"];
    NSString* text = [self tensorRegionText:items];
    XTLexer* lexer = [[XTLexer alloc] initWithSource:text filename:@"<tensor>" diagnostics:self.diagnostics];
    NSMutableArray<XTToken*>* toks = [[lexer tokenise] mutableCopy];
    NSArray<XTToken*>* keepToks = self.tokens;
    NSUInteger keepPos = self.pos;
    self.tokens = toks;
    self.pos = 0;
    self.tensorRegionBusy = YES;
    NSMutableArray<XTASTNode*>* body = [NSMutableArray array];
    while (![self check:XTTokenEOF])
        {
        XTASTNode* s = [self parseStatement];
        if (!s)
            break;
        [body addObject:s];
        }
    self.tensorRegionBusy = NO;
    self.tokens = keepToks;
    self.pos = keepPos;
    XTBlockNode* region = [[XTBlockNode alloc] initWithStatements:body location:at];
    // The locals' initialisers: the statements' own operands.
    NSUInteger off = 0;
    BOOL anyDecl = NO;
    for (NSUInteger j = 0; j < items.count; j++)
        {
        NSArray<XTASTNode*>* leaves = items[j][@"leaves"];
        for (NSUInteger k = 0; k < leaves.count; k++)
            [self tensorRegionPlace:[NSString stringWithFormat:@"__rgx%lu", (unsigned long)(off + k)] with:leaves[k] in:region];
        if (items[j][@"dest"])
            [self tensorRegionPlace:[NSString stringWithFormat:@"__rgxd%lu", (unsigned long)j] with:items[j][@"dest"] in:region];
        if (items[j][@"decl"])
            anyDecl = YES;
        off += leaves.count;
        }
    // A new tensor's declaration stays in the scope around it.
    if (anyDecl)
        region.isDeclList = YES;
    return region;
    }

// The placeholder name's one use in the region replaced by node.
- (void)tensorRegionPlace:(NSString*)name with:(XTASTNode*)node in:(XTBlockNode*)region
    {
    __block XTASTNode* found = nil;
    __block XTASTNode* parent = nil;
    __block void (^walk)(XTASTNode*);
    __weak __block void (^weakWalk)(XTASTNode*);
    weakWalk = walk = ^(XTASTNode* n) {
      XTASTEachChild(n, ^(id c) {
        if (found)
            return;
        if ([c isKindOfClass:[XTIdentifierNode class]] && [((XTIdentifierNode*)c).identName isEqualToString:name])
            {
            found = c;
            parent = n;
            return;
            }
        if ([c isKindOfClass:[XTASTNode class]])
            weakWalk(c);
      });
    };
    walk(region);
    if (found)
        XTASTReplace(parent, found, node);
    }

// The text with the kernel writer's own names (rb, ro and b<k>, o<k>, v<k>,
// c<k>) marked as the region's (`__rg` in front), so each region's pointers
// have names of their own: sibling blocks of one function declaring the same
// name with different types is left to nothing. As the port's tkRegionOwn.
static NSString* XTROwnNames(NSString* s, NSSet<NSString*>* keep)
    {
    NSMutableString* out = [NSMutableString string];
    NSUInteger n = s.length;
    NSUInteger i = 0;
    while (i < n)
        {
        unichar c = [s characterAtIndex:i];
        // A string literal (the kernel call's site) as it is.
        if (c == '"')
            {
            NSUInteger j = i + 1;
            while (j < n && [s characterAtIndex:j] != '"')
                j++;
            j = j < n ? j + 1 : n;
            [out appendString:[s substringWithRange:NSMakeRange(i, j - i)]];
            i = j;
            continue;
            }
        BOOL w = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_';
        if (!w)
            {
            [out appendFormat:@"%C", c];
            i++;
            continue;
            }
        NSUInteger j = i;
        while (j < n)
            {
            unichar d = [s characterAtIndex:j];
            if (!((d >= 'a' && d <= 'z') || (d >= 'A' && d <= 'Z') || (d >= '0' && d <= '9') || d == '_'))
                break;
            j++;
            }
        NSString* word = [s substringWithRange:NSMakeRange(i, j - i)];
        // A new tensor's own name is the statement's, whatever it is.
        BOOL kept = [keep containsObject:word];
        BOOL mine = NO;
        if (!kept && word.length >= 2)
            {
            // rb<j>, ro<j>, b<k>, o<k>, v<k>, c<k>, t<j>.
            NSUInteger from = ([word hasPrefix:@"rb"] || [word hasPrefix:@"ro"]) ? 2 : 1;
            unichar h = [word characterAtIndex:0];
            BOOL digits = from < word.length || from == 2;
            for (NSUInteger k = from; k < word.length && digits; k++)
                {
                unichar d = [word characterAtIndex:k];
                digits = d >= '0' && d <= '9';
                }
            mine = digits && (from == 2 || h == 'b' || h == 'o' || h == 'v' || h == 'c' || h == 't');
            }
        if (mine)
            [out appendString:@"__rg"];
        [out appendString:word];
        i = j;
        }
    return out;
    }

// A word of the kernel writer's element text as statement j's: b<k>, o<k>
// and v<k> shifted by off (its operands come after the earlier statements'),
// c<k> by coff (its repeated subtrees' locals), rb and ro numbered j.
static NSString* XTRShift(NSString* s, NSUInteger j, NSUInteger off, NSUInteger coff)
    {
    NSMutableString* out = [NSMutableString string];
    NSUInteger n = s.length;
    NSUInteger i = 0;
    while (i < n)
        {
        unichar c = [s characterAtIndex:i];
        BOOL w = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_';
        if (!w)
            {
            [out appendFormat:@"%C", c];
            i++;
            continue;
            }
        NSUInteger e = i;
        while (e < n)
            {
            unichar d = [s characterAtIndex:e];
            if (!((d >= 'a' && d <= 'z') || (d >= 'A' && d <= 'Z') || (d >= '0' && d <= '9') || d == '_'))
                break;
            e++;
            }
        NSString* word = [s substringWithRange:NSMakeRange(i, e - i)];
        i = e;
        if ([word isEqualToString:@"rb"] || [word isEqualToString:@"ro"])
            {
            [out appendFormat:@"%@%lu", word, (unsigned long)j];
            continue;
            }
        unichar h = [word characterAtIndex:0];
        BOOL digits = word.length >= 2;
        for (NSUInteger k = 1; k < word.length && digits; k++)
            {
            unichar d = [word characterAtIndex:k];
            digits = d >= '0' && d <= '9';
            }
        if (digits && (h == 'b' || h == 'o' || h == 'v' || h == 'c'))
            {
            NSUInteger num = (NSUInteger)[word substringFromIndex:1].integerValue;
            [out appendFormat:@"%C%lu", h, (unsigned long)(num + (h == 'c' ? coff : off))];
            continue;
            }
        [out appendString:word];
        }
    return out;
    }

// The number of c<k> locals an element's lets declare (the largest k + 1).
static NSUInteger XTRLocals(NSString* lets)
    {
    NSUInteger most = 0;
    NSArray<NSString*>* words = [lets componentsSeparatedByCharactersInSet:
                                          [[NSCharacterSet alphanumericCharacterSet] invertedSet]];
    for (NSString* w in words)
        if (w.length >= 2 && [w characterAtIndex:0] == 'c')
            {
            BOOL digits = YES;
            for (NSUInteger k = 1; k < w.length && digits; k++)
                digits = [w characterAtIndex:k] >= '0' && [w characterAtIndex:k] <= '9';
            if (digits)
                most = MAX(most, (NSUInteger)[w substringFromIndex:1].integerValue + 1);
            }
    return most;
    }

// The region's text (see the file's comment): the statements in order,
// statement j's names numbered j, its operands after the earlier ones'.
- (NSString*)tensorRegionText:(NSArray<NSDictionary*>*)items
    {
    NSString* goalAttr = self.goalDefault == 1 ? @" :goal(speed)" : @" :goal(accuracy)";
    BOOL anyDecl = NO;
    for (NSDictionary* it in items)
        if (it[@"decl"])
            anyDecl = YES;
    BOOL fused = items.count > 1;
    NSMutableString* head = [NSMutableString string];      // locals and dimensions
    NSMutableString* flat = [NSMutableString string];      // the guard
    NSMutableString* decls = [NSMutableString string];     // new tensors' declarations
    NSMutableString* setup = [NSMutableString string];     // inside the guard: allocations, pointers
    NSMutableString* body = [NSMutableString string];      // the loop's body
    NSMutableString* fallback = [NSMutableString string];  // the kernels, in order
    NSMutableArray<NSString*>* destNames = [NSMutableArray array];   // set destinations' locals
    NSMutableArray<NSString*>* operands = [NSMutableArray array];    // tensor operands' locals (not temporaries)
    NSUInteger off = 0;
    NSUInteger coff = 0;
    for (NSUInteger j = 0; j < items.count; j++)
        {
        NSDictionary* it = items[j];
        NSDictionary* parts = it[@"parts"];
        NSArray<NSString*>* kind = parts[@"kind"];
        NSArray<NSString*>* elem = parts[@"elem"];
        NSArray<NSNumber*>* rank = parts[@"rank"];
        NSArray<XTASTNode*>* leaves = it[@"leaves"];
        NSInteger R = [parts[@"R"] integerValue];
        NSString* er = parts[@"er"];
        NSString* dc = parts[@"dc"];
        BOOL set = [parts[@"set"] boolValue];
        XTVariableDeclNode* decl = it[@"decl"];
        XTSourceLocation* at = it[@"at"];
        NSString* P = [XTParser tensorRegionSimdPtr:er];
        // A leaf naming an earlier statement's new tensor: that statement's
        // element, t<i>, in the loop.
        NSMutableDictionary<NSNumber*, NSNumber*>* temp = [NSMutableDictionary dictionary];
        for (NSUInteger k = 0; k < leaves.count; k++)
            {
            if (![leaves[k] isKindOfClass:[XTIdentifierNode class]] || ![kind[k] isEqualToString:@"t"])
                continue;
            NSString* nm = ((XTIdentifierNode*)leaves[k]).identName;
            for (NSUInteger q = 0; q < j; q++)
                {
                XTVariableDeclNode* dq = items[q][@"decl"];
                if (dq && [dq.varName isEqualToString:nm])
                    temp[@(k)] = @(q);
                }
            }
        NSString* dn = set ? [NSString stringWithFormat:@"__rgd%lu", (unsigned long)j] : decl.varName;
        if (set)
            {
            [head appendFormat:@"%@ %@ = __rgxd%lu;\n", dc, dn, (unsigned long)j];
            [destNames addObject:dn];
            }
        NSInteger firstT = -1;
        for (NSUInteger k = 0; k < kind.count; k++)
            {
            BOOL isT = [kind[k] isEqualToString:@"t"];
            if (isT && firstT < 0 && !temp[@(k)])
                firstT = (NSInteger)k;
            // An earlier statement's new tensor is read by its own name: it
            // does not exist yet up here.
            if (temp[@(k)])
                continue;
            [head appendFormat:@"%@ __rg%lu = __rgx%lu;\n",
                               isT ? [XTParser tensorRegionClass:elem[k] rank:rank[k].integerValue] : [XTParser tensorRegionSource:elem[k]],
                               (unsigned long)(off + k), (unsigned long)(off + k)];
            }
        NSString* shapeOf = set ? dn : firstT >= 0 ? [NSString stringWithFormat:@"__rg%lu", (unsigned long)(off + (NSUInteger)firstT)] : nil;
        NSMutableString* dims = [NSMutableString string];
        NSMutableString* total = [NSMutableString string];
        for (NSInteger k = 0; k < R; k++)
            {
            [head appendFormat:@"u64 __rgn%lu_%ld = %@;\n", (unsigned long)j, (long)k,
                               shapeOf ? [NSString stringWithFormat:@"%@._shape[%ld]", shapeOf, (long)k] : @"1"];
            [dims appendFormat:@"%@__rgn%lu_%ld", k ? @", " : @"", (unsigned long)j, (long)k];
            [total appendFormat:@"%@__rgn%lu_%ld", k ? @" * " : @"", (unsigned long)j, (long)k];
            }
        [head appendFormat:@"u64 __rgtotal%lu = %@;\n", (unsigned long)j, R ? total : @"1"];
        // The guard: this statement flat, and (after the first) of the first
        // one's shape.
        NSMutableString* f = [NSMutableString stringWithString:shapeOf ? @"" : @"false"];
        if (j == 0 && shapeOf)
            [f appendFormat:@"__rgtotal0 >= 32768"];
        else if (shapeOf)
            {
            [f appendFormat:@"__rgtotal%lu == __rgtotal0", (unsigned long)j];
            for (NSInteger k = 0; k < R; k++)
                [f appendFormat:@" && __rgn%lu_%ld == __rgn0_%ld", (unsigned long)j, (long)k, (long)k];
            }
        if (set)
            [f appendFormat:@" && %@.isContiguous() && !%@.__repeats()", dn, dn];
        for (NSUInteger k = 0; k < kind.count; k++)
            {
            if (![kind[k] isEqualToString:@"t"] || temp[@(k)])
                continue;
            if (rank[k].integerValue < R)
                {
                [f setString:@"false"];
                break;
                }
            [f appendFormat:@" && __rg%lu.isContiguous()", (unsigned long)(off + k)];
            for (NSInteger q = 0; q < R; q++)
                [f appendFormat:@" && __rg%lu._shape[%ld] == __rgn%lu_%ld", (unsigned long)(off + k), (long)q, (unsigned long)j, (long)q];
            if (set && !fused && [elem[k] isEqualToString:er])
                [f appendFormat:@" && __rg%lu._storage != %@._storage", (unsigned long)(off + k), dn];
            [operands addObject:[NSString stringWithFormat:@"__rg%lu", (unsigned long)(off + k)]];
            }
        [flat appendFormat:@"%@(%@)", flat.length ? @" && " : @"", f];
        if (decl)
            [decls appendFormat:@"%@ %@;\n", dc, decl.varName];
        BOOL dead = [it[@"dead"] boolValue];
        if (!set && !dead)
            [setup appendFormat:@"%@ = %@_make(%@);\n", decl.varName, dc, dims];
        if (!dead)
            [setup appendFormat:@"%@ rb%lu = (%@)%@._storage.data;\nu64 ro%lu = %@._offset;\n", P, (unsigned long)j, P, dn,
                                (unsigned long)j, dn];
        for (NSUInteger k = 0; k < kind.count; k++)
            {
            if ([kind[k] isEqualToString:@"s"])
                {
                [setup appendFormat:@"%@ v%lu = __rg%lu;\n", [XTParser tensorRegionSource:elem[k]], (unsigned long)(off + k),
                                    (unsigned long)(off + k)];
                continue;
                }
            if (temp[@(k)])
                continue;
            NSString* Pk = [XTParser tensorRegionSimdPtr:elem[k]];
            [setup appendFormat:@"%@ b%lu = (%@)__rg%lu._storage.data;\nu64 o%lu = __rg%lu._offset;\n", Pk, (unsigned long)(off + k), Pk,
                                (unsigned long)(off + k), (unsigned long)(off + k), (unsigned long)(off + k)];
            }
        // The element: the kernel writer's, with this statement's numbers; a
        // read of an earlier new tensor is that statement's element.
        NSString* lets = XTRShift(parts[@"lets"], j, off, coff);
        NSString* value = XTRShift(parts[@"value"], j, off, coff);
        for (NSNumber* k in temp)
            {
            NSString* read = [NSString stringWithFormat:@"b%lu[o%lu + i]", (unsigned long)(off + k.unsignedIntegerValue),
                                                        (unsigned long)(off + k.unsignedIntegerValue)];
            NSString* with = [NSString stringWithFormat:@"t%@", temp[k]];
            lets = [lets stringByReplacingOccurrencesOfString:read withString:with];
            value = [value stringByReplacingOccurrencesOfString:read withString:with];
            }
        if (fused && dead)
            [body appendFormat:@"%@%@ t%lu = %@;\n", lets, [XTParser tensorRegionSource:er], (unsigned long)j, value];
        else if (fused)
            [body appendFormat:@"%@%@ t%lu = %@;\nrb%lu[ro%lu + i] = t%lu;\n", lets, [XTParser tensorRegionSource:er], (unsigned long)j,
                               value, (unsigned long)j, (unsigned long)j, (unsigned long)j];
        else
            [body appendFormat:@"%@rb%lu[ro%lu + i] = %@;\n", lets, (unsigned long)j, (unsigned long)j, value];
        // The fallback: the kernel, with the same locals.
        NSMutableString* args = [NSMutableString stringWithString:set ? dn : @""];
        for (NSUInteger k = 0; k < kind.count; k++)
            {
            NSString* a = temp[@(k)] ? ((XTVariableDeclNode*)items[temp[@(k)].unsignedIntegerValue][@"decl"]).varName
                                     : [NSString stringWithFormat:@"__rg%lu", (unsigned long)(off + k)];
            [args appendFormat:@"%@%@", args.length ? @", " : @"", a];
            }
        NSString* site = [NSString stringWithFormat:@"%@:%lu", at.filename.lastPathComponent ?: @"?", (unsigned long)at.line];
        if (set)
            [fallback appendFormat:@"__tk_%@(%@, \"%@\");\n", parts[@"hash"], args, site];
        else
            [fallback appendFormat:@"%@ = __tk_%@(%@, \"%@\");\n", decl.varName, parts[@"hash"], args, site];
        off += kind.count;
        coff += XTRLocals(parts[@"lets"]);
        }
    // Joined statements: no operand shares storage with a destination, nor
    // two destinations one another (a new tensor is its own).
    if (fused)
        {
        for (NSString* d in destNames)
            {
            for (NSString* o in operands)
                [flat appendFormat:@" && %@._storage != %@._storage", o, d];
            for (NSString* d2 in destNames)
                if ([d compare:d2] == NSOrderedAscending)
                    [flat appendFormat:@" && %@._storage != %@._storage", d, d2];
            }
        }
    NSMutableString* s = [NSMutableString string];
    if (!anyDecl)
        [s appendString:@"{\n"];
    [s appendString:head];
    [s appendString:decls];
    [s appendFormat:@"if (%@)\n{\n%@par tensor_region%@\n{\nfor (u64 i in 0..__rgtotal0)\n{\n%@}\n}\n}\nelse\n{\n%@}\n", flat, setup,
                    goalAttr, body, fallback];
    if (!anyDecl)
        [s appendString:@"}\n"];
    // Each region's own names: a new tensor's region declares them in the
    // scope around it, beside the next one's. The placeholders and the new
    // tensors' own names stay.
    NSMutableSet<NSString*>* keep = [NSMutableSet set];
    for (NSDictionary* it in items)
        if (it[@"decl"])
            [keep addObject:((XTVariableDeclNode*)it[@"decl"]).varName];
    NSString* own = [NSString stringWithFormat:@"__rg%lu_", (unsigned long)self.tensorRegionCount++];
    NSString* out = [XTROwnNames(s, keep) stringByReplacingOccurrencesOfString:@"__rgx" withString:@"\x01"];
    out = [out stringByReplacingOccurrencesOfString:@"__rg" withString:own];
    return [out stringByReplacingOccurrencesOfString:@"\x01" withString:@"__rgx"];
    }

@end
