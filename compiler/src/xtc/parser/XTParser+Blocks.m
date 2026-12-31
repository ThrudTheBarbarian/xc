/****************************************************************************\
|* XTParser+Blocks.m — blocks v1 (private:docs/Design/blocks.md, task #26).
|*
|* Blocks are desugared ENTIRELY at parse time. The parser is the lexical
|* walker — it sees every declaration in scope order — so it can do the
|* capture analysis itself and emit only constructs the rest of the
|* pipeline already understands:
|*
|*   block b u32(u16 x, u16 y) = { return x + y; }
|*
|* becomes (1) a per-signature BASE class, synthesised once:
|*
|*   class Blk$u32$u16$u16 { u32 invoke(u16 p0, u16 p1) { return (u32)0; } }
|*
|* (2) a per-literal IMPL subclass whose ivars are the captures and whose
|* invoke override is the literal's body (capture names stay verbatim, so
|* the body's identifiers resolve to the ivars with no rewriting at all):
|*
|*   class BlkImpl$0 : Blk$u32$u16$u16 {
|*       <capture ivars…>
|*       void _set(<captures>) { <ivar stores> }        // only if captures
|*       u32 invoke(u16 x, u16 y) { return x + y; }
|*       static Blk$u32$u16$u16* mk(<captures>) {
|*           BlkImpl$0* t = new BlkImpl$0();
|*           t._set(…);
|*           return t;
|*       }
|*   }
|*
|* and (3) the literal site becomes `BlkImpl$0.mk(<captured names>)`.
|* The declared variable is a plain class POINTER to the base class, so
|* ARC, params, returns, ivars, `auto` and null-tests all ride the
|* existing class-pointer machinery; a call through the variable —
|* `b(3, 4)` — is rewritten here to `b.invoke(3, 4)`, virtual dispatch
|* through the vtable the invoke override already pays for. Sema and the
|* lowering see NOTHING new; there is no block node kind.
|*
|* v1 scope (the design note's staging): captures are BY VALUE, locals
|* and parameters only. Capturing `self`/ivars is a parse error with
|* guidance; `auto` locals must be given an explicit type to be captured
|* (their type is not known until sema). `&obj.method` as a block value
|* is v1.1 (needs a one-ivar wrapper impl).
\****************************************************************************/

#import "XTParser+Private.h"
#import "XTArrayType.h"
#import "XTToken.h"
#import "XTTypeTable.h"
#import <objc/runtime.h>

// XTParser+ParFrame.m: the identifier names and called function names under
// an AST node (#2161).
void XTParCollectNames(XTASTNode* n, NSMutableOrderedSet* ids, NSMutableOrderedSet* calls);

// The value of an expression made of integer literals, casts and + - *, else
// `*ok` stays NO: a grid's extent when it is a constant. Mirrored in the port.
static int64_t parFoldConstant(XTASTNode* e, BOOL* ok)
    {
    if ([e isKindOfClass:[XTLiteralIntNode class]])
        {
        *ok = YES;
        return ((XTLiteralIntNode*)e).intValue;
        }
    if ([e isKindOfClass:[XTCastExprNode class]])
        return parFoldConstant(((XTCastExprNode*)e).operand, ok);
    if ([e isKindOfClass:[XTBinaryExprNode class]])
        {
        XTBinaryExprNode* b = (XTBinaryExprNode*)e;
        BOOL okl = NO, okr = NO;
        int64_t l = parFoldConstant(b.left, &okl);
        int64_t r = parFoldConstant(b.right, &okr);
        if (okl && okr && (b.op == XTBinaryOpAdd || b.op == XTBinaryOpSub || b.op == XTBinaryOpMul))
            {
            *ok = YES;
            return b.op == XTBinaryOpAdd ? l + r : b.op == XTBinaryOpSub ? l - r : l * r;
            }
        }
    *ok = NO;
    return 0;
    }

// The element type when t is a pointer to numbers (an integer, float, double,
// bool or small float; not an enum, which the port knows by name only), else
// nil. Such a capture, `simd:` or plain, is a GPU buffer sized at run time by
// the block it points into (par-blocks.md §3). An f4[] is sized in bytes:
// sizeof(f4) is 1, and the runtime measures the bytes to the block's end.
// Mirrored in the port (parPrimPointee).
static XTType* _Nullable parPrimPointee(XTType* t)
    {
    if (![t isKindOfClass:[XTPointerType class]])
        return nil;
    XTType* e = ((XTPointerType*)t).pointeeType;
    if (!e || e.kind == XTTypeKindEnum)
        return nil;
    if (e.isFloatPack)
        return e;
    return (e.isInteger || e.isFloating || e.kind == XTTypeKindBool) ? e : nil;
    }

// A captured tensor's rank, or 0 when t is no tensor: the class
// `__tensor_<E>_<R>` (XTParser+Tensors.m), R its last character. Mirrored in
// the port (parTensorRank).
static NSInteger parTensorRank(XTType* t)
    {
    if (t.kind != XTTypeKindClass || ![t.displayName hasPrefix:@"__tensor_"] || t.displayName.length < 12)
        return 0;
    unichar c = [t.displayName characterAtIndex:t.displayName.length - 1];
    return c >= '1' && c <= '8' ? c - '0' : 0;
    }

// A captured tensor's element type: the class name's middle, each `_` a
// pack's `$` (`__tensor_f8_e5m2_2` holds `f8$e5m2`). Mirrored in the port
// (parTensorElement).
static XTType* _Nullable parTensorElement(XTType* t, XTTypeTable* tt)
    {
    NSString* n = t.displayName;
    NSString* e = [[n substringWithRange:NSMakeRange(9, n.length - 11)] stringByReplacingOccurrencesOfString:@"_"
                                                                                                 withString:@"$"];
    return [XTType packTypeNamed:e] ?: [tt typeForName:e];
    }

// Whether t is an f4 array or f4[]: its elements are nibbles, so a write of
// a[i] for each i in a range covers its bytes only when the range is whole
// pairs, and gpuWritesAll / gpuWritesAllOwn, which the runtime checks by
// items against bytes, do not claim it. Mirrored in the port (parF4Elements).
static BOOL parF4Elements(XTType* t)
    {
    if ([t isKindOfClass:[XTArrayType class]])
        return ((XTArrayType*)t).elementType == [XTType f4Type];
    if ([t isKindOfClass:[XTPointerType class]])
        return ((XTPointerType*)t).pointeeType == [XTType f4Type];
    return NO;
    }

// The count a fixed array's bytes are reckoned from (count * sizeof(element)):
// its elements, or for an f4 array, two to a byte, its bytes. Mirrored in the
// port (parByteCount).
static int64_t parByteCount(XTArrayType* at)
    {
    if (at.elementType == [XTType f4Type])
        return ((int64_t)at.elementCount + 1) / 2;
    return (int64_t)at.elementCount;
    }

// An array reduction's code for ParFnChunk.arrMerge: the array's bytes << 8,
// the operator << 4 (1 +, 2 |, 3 &, 4 ^), the element's width in bytes. 0 when
// t is no one-dimensional array of integers of a size known when the program
// is built, or op is none of + | & ^. Mirrored in the port (parArrCode).
static int64_t parArrCode(XTType* t, NSString* op)
    {
    if (![t isKindOfClass:[XTArrayType class]])
        return 0;
    XTArrayType* at = (XTArrayType*)t;
    XTType* e = at.elementType;
    if ([e isKindOfClass:[XTArrayType class]] || at.elementCount == 0)
        return 0;
    NSString* n = e.displayName;
    int64_t w = [n isEqualToString:@"u8"] || [n isEqualToString:@"i8"]     ? 1
                : [n isEqualToString:@"u16"] || [n isEqualToString:@"i16"] ? 2
                : [n isEqualToString:@"u32"] || [n isEqualToString:@"i32"] ? 4
                : [n isEqualToString:@"u64"] || [n isEqualToString:@"i64"] ? 8
                                                                           : 0;
    if (!w)
        return 0;
    // min and max (#143): 5 and 6 over unsigned elements, 7 and 8 over signed.
    BOOL sgn = [n hasPrefix:@"i"];
    int64_t o = [op isEqualToString:@"+"] ? 1 : [op isEqualToString:@"|"] ? 2 : [op isEqualToString:@"&"] ? 3
                : [op isEqualToString:@"^"] ? 4 : [op isEqualToString:@"min"] ? (sgn ? 7 : 5)
                : [op isEqualToString:@"max"] ? (sgn ? 8 : 6) : 0;
    if (!o)
        return 0;
    return (((int64_t)at.elementCount * w) << 8) | (o << 4) | w;
    }

// The struct when t is a pointer to one (#113): a heap array of structs
// (`new P[n]`), sized at run time like a pointer to numbers once its block is
// page-aligned and registered (the struct allocators do that from 64 KB). The
// kernels hold it as words (#37). Mirrored in the port (parStructPointee).
static XTType* _Nullable parStructPointee(XTType* t)
    {
    if (![t isKindOfClass:[XTPointerType class]])
        return nil;
    XTType* e = ((XTPointerType*)t).pointeeType;
    return e && e.kind == XTTypeKindStruct ? e : nil;
    }

NS_ASSUME_NONNULL_BEGIN

// ── parser-side block state (associated storage lives in XTParser via the
//    class-extension properties declared in XTParser+Private.h) ────────────

@implementation XTParser (Blocks)

/****************************************************************************\
|* Lazily-created state accessors. The parser object predates blocks;
|* rather than threading new ivars through its designated initialiser,
|* the five pieces of state live in one mutable dictionary created on
|* first use. (One dictionary, not five properties, so the class
|* extension stays untouched and the state is trivially resettable.)
\****************************************************************************/
- (NSMutableDictionary*)blkState
    {
    static const void* kBlkStateKey = &kBlkStateKey;
    NSMutableDictionary* st = objc_getAssociatedObject(self, kBlkStateKey);
    if (!st)
        {
        st = [NSMutableDictionary dictionary];
        st[@"scopes"] = [NSMutableArray array];          // of NSMutableDictionary name→info
        st[@"frames"] = [NSMutableArray array];          // capture frames (nested literals)
        st[@"classes"] = [NSMutableArray array];         // synthesised XTClassDeclNode, emit order
        st[@"bases"] = [NSMutableDictionary dictionary]; // mangled → @[ret, params(XTParamNode)]
        st[@"firstFile"] = [NSMutableDictionary dictionary]; // mangled → the file that first named it (#1853)
        st[@"firstAt"] = [NSMutableDictionary dictionary];   // mangled → where it was first named (#2119)
        st[@"counter"] = @(0);
        st[@"classIvars"] = [NSMutableDictionary dictionary];  // class → its own ivar names
        st[@"classParents"] = [NSMutableDictionary dictionary]; // class → parent class
        objc_setAssociatedObject(self, kBlkStateKey, st,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    return st;
    }

- (NSMutableArray*)blkScopes
    {
    return self.blkState[@"scopes"];
    }
- (NSMutableArray*)blkFrames
    {
    return self.blkState[@"frames"];
    }
- (NSMutableArray*)blkClasses
    {
    return self.blkState[@"classes"];
    }
- (NSMutableDictionary*)blkBases
    {
    return self.blkState[@"bases"];
    }
// The file that first named each block type's base class (#1853). As the
// port's blkFirstFiles.
- (NSDictionary<NSString*, NSString*>*)blockFirstFiles
    {
    return [self.blkState[@"firstFile"] copy];
    }
/****************************************************************************\
|* What the imported interfaces say of blocks (#1622), for the unit's own
|* parse only: the signatures their types name, whose base classes this unit
|* makes as if it had spelled them, so a type naming one has its class and a
|* call through such a block resolves; and the free functions that return a
|* block, so `auto b = makeAdder(5);` binds a block as for one of the unit's
|* own functions. Mirrored in the port (addImportedBlockBase / addImportedBlockFnRet).
\****************************************************************************/
- (void)addImportedBlockBases:(NSDictionary<NSString*, NSArray*>*)bases
                    fnReturns:(NSDictionary<NSString*, XTType*>*)fnReturns
    {
    for (NSString* nm in bases)
        if (![self blkBases][nm])
            [self blkBases][nm] = bases[nm];
    if (fnReturns.count && !self.blkState[@"fnRet"])
        self.blkState[@"fnRet"] = [NSMutableDictionary dictionary];
    for (NSString* nm in fnReturns)
        if (!self.blkState[@"fnRet"][nm])
            self.blkState[@"fnRet"][nm] = fnReturns[nm];
    }
/****************************************************************************\
|* The ivar names a block in the class being parsed cannot capture: that
|* class's own and its parents' (as far as this parse has seen them). A
|* class's names stay with the class, so a global or a local in code outside
|* it (`u32 key[n];` in main, after a library class with a `key` ivar) is
|* captured like any other name. Mirrored in the port (blkIsIvar).
\****************************************************************************/
- (void)blkEnterClass:(nullable NSString*)name parent:(nullable NSString*)parent
    {
    if (name && parent)
        self.blkState[@"classParents"][name] = parent;
    if (name)
        self.blkState[@"curClass"] = name;
    else
        [self.blkState removeObjectForKey:@"curClass"];
    }

- (void)blkLeaveClass:(nullable NSString*)saved
    {
    if (saved)
        self.blkState[@"curClass"] = saved;
    else
        [self.blkState removeObjectForKey:@"curClass"];
    }

- (void)blkAddIvarName:(NSString*)name
    {
    NSString* cls = self.blkState[@"curClass"];
    if (!cls)
        return;
    NSMutableDictionary* all = self.blkState[@"classIvars"];
    NSMutableSet* own = all[cls];
    if (!own)
        all[cls] = own = [NSMutableSet set];
    [own addObject:name];
    }

// Bounded by the number of classes, which a cycle cannot outrun, not by 64
// hops (#334).
- (BOOL)blkIsIvar:(NSString*)name
    {
    NSDictionary* all = self.blkState[@"classIvars"];
    NSDictionary* parents = self.blkState[@"classParents"];
    NSString* cls = self.blkState[@"curClass"];
    for (NSUInteger hop = 0; cls && hop <= parents.count; hop++)
        {
        if ([all[cls] containsObject:name])
            return YES;
        cls = parents[cls];
        }
    return NO;
    }

/****************************************************************************\
|* The method names of the class whose body starts at the current token (just
|* past its `{`), read from the tokens so a method declared after the one being
|* parsed counts too: at the body's own level, a name followed by `(` that is
|* not in an ivar's initialiser, not after `.` or `:`, and not `since`. A bare
|* call to one of them, or to a parent's, means `self.m(…)`, which a block
|* cannot make (blkNoteBareCall). The same walk reads the names of the class's
|* ivars, those declared after the method being parsed among them
|* (blkIsLaterIvar): at the body's own level, outside type arguments and
|* initialisers, a name that is not a type, not after `.`, `:` or `<`, and
|* followed by `;`, `,`, `=` or `[`; with where its member starts and where
|* the name is, for its type (blkLaterIvarType). Mirrored in the port
|* (blkScanMethods).
\****************************************************************************/
- (void)blkScanMethodNames
    {
    NSString* cls = self.blkState[@"curClass"];
    if (!cls)
        return;
    NSMutableDictionary* all = self.blkState[@"classMethods"];
    if (!all)
        self.blkState[@"classMethods"] = all = [NSMutableDictionary dictionary];
    NSMutableSet* own = all[cls];
    if (!own)
        all[cls] = own = [NSMutableSet set];
    NSMutableDictionary* allIvars = self.blkState[@"classIvarNames"];
    if (!allIvars)
        self.blkState[@"classIvarNames"] = allIvars = [NSMutableDictionary dictionary];
    NSMutableSet* ivars = allIvars[cls];
    if (!ivars)
        allIvars[cls] = ivars = [NSMutableSet set];
    NSMutableDictionary* allAt = self.blkState[@"classIvarAt"];
    if (!allAt)
        self.blkState[@"classIvarAt"] = allAt = [NSMutableDictionary dictionary];
    NSMutableDictionary* at = allAt[cls];
    if (!at)
        allAt[cls] = at = [NSMutableDictionary dictionary];
    NSUInteger member = 0;
    NSInteger braces = 0, parens = 0, angles = 0;
    BOOL inInit = NO, ivInit = NO;
    XTTokenType prev = XTTokenEOF;
    for (NSUInteger i = 0;; i++)
        {
        XTToken* t = [self peekToken:i];
        XTTokenType ty = t.type;
        if (ty == XTTokenEOF)
            break;
        if (ty == XTTokenLBrace)
            braces++;
        else if (ty == XTTokenRBrace)
            {
            if (braces == 0)
                break;
            if (--braces == 0)
                {
                inInit = ivInit = NO;
                member = i + 1;
                }
            }
        else if (braces == 0)
            {
            if (parens == 0 && !ivInit)
                {
                if (ty == XTTokenLess)
                    angles++;
                else if (ty == XTTokenGreater && angles > 0)
                    angles--;
                else if (ty == XTTokenShiftRight)
                    angles = angles > 2 ? angles - 2 : 0;
                else if (ty == XTTokenSemicolon)
                    angles = 0;
                }
            if (parens == 0 && ty == XTTokenComma && angles == 0)
                ivInit = NO;
            if (ty == XTTokenLParen)
                parens++;
            else if (ty == XTTokenRParen && parens > 0)
                parens--;
            else if (parens == 0 && ty == XTTokenAssign)
                inInit = ivInit = YES;
            else if (parens == 0 && ty == XTTokenSemicolon)
                {
                inInit = ivInit = NO;
                member = i + 1;
                }
            else if (parens == 0 && ty == XTTokenIdentifier && !inInit && prev != XTTokenDot && prev != XTTokenColon &&
                     [self peekToken:i + 1].type == XTTokenLParen && ![t.value isEqualToString:@"since"])
                [own addObject:t.value];
            else if (parens == 0 && !inInit && prev != XTTokenDot && prev != XTTokenColon &&
                     (ty == XTTokenRelease || ty == XTTokenRetain || ty == XTTokenDelete) &&
                     [self peekToken:i + 1].type == XTTokenLParen && [self blkOneParamAt:i + 2])
                {
                NSMutableDictionary* allRo = self.blkState[@"classRefops"];
                if (!allRo)
                    self.blkState[@"classRefops"] = allRo = [NSMutableDictionary dictionary];
                NSMutableSet* ro = allRo[cls];
                if (!ro)
                    allRo[cls] = ro = [NSMutableSet set];
                [ro addObject:t.value];
                }
            if (parens == 0 && angles == 0 && !ivInit && ty == XTTokenIdentifier && prev != XTTokenDot &&
                prev != XTTokenColon && prev != XTTokenLess && ![self.typeTable isTypeName:t.value])
                {
                XTTokenType nx = [self peekToken:i + 1].type;
                if (nx == XTTokenSemicolon || nx == XTTokenComma || nx == XTTokenAssign || nx == XTTokenLBracket)
                    {
                    [ivars addObject:t.value];
                    if (!at[t.value])
                        at[t.value] = @[ @(self.pos + member), @(self.pos + i), t ];
                    }
                }
            }
        prev = ty;
        }
    }

// Whether the parameter list whose first token is i tokens ahead (just past its
// `(`) declares exactly one parameter: not empty, not `(void)`, and no comma at
// its own level.
- (BOOL)blkOneParamAt:(NSUInteger)i
    {
    XTTokenType t0 = [self peekToken:i].type;
    if (t0 == XTTokenRParen)
        return NO;
    if (t0 == XTTokenVoid && [self peekToken:i + 1].type == XTTokenRParen)
        return NO;
    NSUInteger depth = 1;
    for (;; i++)
        {
        XTTokenType t = [self peekToken:i].type;
        if (t == XTTokenEOF || t == XTTokenSemicolon || t == XTTokenLBrace)
            return NO;
        if (t == XTTokenLParen)
            depth++;
        else if (t == XTTokenRParen)
            {
            if (--depth == 0)
                return YES;
            }
        else if (t == XTTokenComma && depth == 1)
            return NO;
        }
    }

// `release(x);` in a class (or a subclass of one) that declares a method
// `release` of one parameter calls that method, as an unqualified call to any
// other method would; elsewhere it is the reference operation (#1902).
// Likewise `retain` and `delete`.
- (BOOL)refopIsOwnMethod
    {
    if ([self peekToken:1].type != XTTokenLParen)
        return NO;
    NSString* kw = [self peekToken:0].value;
    NSDictionary* all = self.blkState[@"classRefops"];
    NSDictionary* parents = self.blkState[@"classParents"];
    NSString* cls = self.blkState[@"curClass"];
    for (NSUInteger hop = 0; cls && hop <= parents.count; hop++)
        {
        if ([all[cls] containsObject:kw])
            return YES;
        cls = parents[cls];
        }
    return NO;
    }

// An ivar of the class being parsed that the parse has not reached yet: its
// body declares it (blkScanMethodNames), and no binding names it.
- (BOOL)blkIsLaterIvar:(NSString*)name
    {
    NSString* cls = self.blkState[@"curClass"];
    return cls && [self.blkState[@"classIvarNames"][cls] containsObject:name] && ![self blkLookup:name depth:NULL];
    }

// The type of an ivar the class declares further down (blkIsLaterIvar), read
// from its declaration's tokens as the class body will read them: the
// member's modifiers, its type, and an array suffix after its first name. Nil
// when the tokens are not the ones the class body was read from. A written
// par block captures the ivar with it (#513). As the port (blkLaterIvarType).
- (nullable XTType*)blkLaterIvarType:(NSString*)name
    {
    if (![self blkIsLaterIvar:name])
        return nil;
    NSArray* at = self.blkState[@"classIvarAt"][self.blkState[@"curClass"]][name];
    NSUInteger from = [at[0] unsignedIntegerValue], nameAt = [at[1] unsignedIntegerValue];
    if (!at || nameAt >= self.tokens.count || self.tokens[nameAt] != at[2])
        return nil;
    NSUInteger saved = self.pos;
    BOOL outlet = self.lastTypeIsOutlet, wb = self.lastTypeIsBlockWb, secret = self.lastTypeIsSecret;
    NSString* blockName = self.lastBlockDeclName;
    NSString* blockBase = self.lastBlockBaseName;
    NSArray<XTParamNode*>* blockParams = self.lastBlockParams;
    XTType* blockRet = self.lastBlockRet;
    self.pos = from;
    while (YES)
        {
        XTTokenType ty = [self currentToken].type;
        if (ty == XTTokenStatic || ty == XTTokenFinal || ty == XTTokenOptional || ty == XTTokenInline ||
            ty == XTTokenVolatile || ty == XTTokenRegister || ty == XTTokenGlobal)
            [self advance];
        else if (ty == XTTokenIdentifier && [[self currentToken].value isEqualToString:@"since"] &&
                 [self peekToken:1].type == XTTokenLParen)
            {
            while (![self check:XTTokenRParen] && ![self check:XTTokenEOF])
                [self advance];
            [self advance];
            }
        else if ([self memberAccessWord] >= 0)
            [self advance]; // public … readonly (#943)
        else
            break;
        }
    XTType* t = [self parseType];
    if (t && [self check:XTTokenIdentifier])
        {
        [self advance];
        if ([self emptyBracketsArePointer])
            t = [XTPointerType pointerToType:t
                                   placement:XTPointerPlacementMain
                                      isWeak:NO
                                      isSimd:NO];
        else if ([self match:XTTokenLBracket])
            {
            NSUInteger count = 0;
            if (![self check:XTTokenRBracket])
                count = [self resolveArraySizeExpr:[self parseExpression]];
            t = [XTArrayType arrayOfType:t count:count];
            }
        }
    self.pos = saved;
    self.lastTypeIsOutlet = outlet;
    self.lastTypeIsSecret = secret;
    self.lastTypeIsBlockWb = wb;
    self.lastBlockDeclName = blockName;
    self.lastBlockBaseName = blockBase;
    self.lastBlockParams = blockParams;
    self.lastBlockRet = blockRet;
    return t;
    }

// A method of the class being parsed or of a parent (blkScanMethodNames).
- (BOOL)blkIsMethod:(NSString*)name
    {
    NSDictionary* all = self.blkState[@"classMethods"];
    NSDictionary* parents = self.blkState[@"classParents"];
    NSString* cls = self.blkState[@"curClass"];
    for (NSUInteger hop = 0; cls && hop <= parents.count; hop++)
        {
        if ([all[cls] containsObject:name])
            return YES;
        cls = parents[cls];
        }
    return NO;
    }

/****************************************************************************\
|* A bare call `m(…)` in a block or par body, `m` a method of the enclosing
|* class and no local or parameter: it means `self.m(…)`, and a block cannot
|* capture self. Said here, as `self.m(…)` is, rather than left to sema, which
|* reads the body outside the class and reports `m` undeclared; under
|* --par-style=auto the error takes the block form back and the loop stays a
|* loop. As the port.
\****************************************************************************/
- (void)blkNoteBareCall:(NSString*)name at:(XTSourceLocation*)loc
    {
    if ([self blkFrames].count)
        [self blkBareCallCheck:name at:loc];
    }

// blkNoteBareCall's test and error, inside a frame.
- (void)blkBareCallCheck:(NSString*)name at:(XTSourceLocation*)loc
    {
    if ([self blkLookup:name depth:NULL] || ![self blkIsMethod:name])
        return;
    [self.diagnostics emitError:[NSString stringWithFormat:
                                              @"a block cannot call the method '%@': it needs 'self', and a block "
                                              @"cannot capture 'self' (v1 captures locals and parameters only) — copy "
                                              @"it into a local first, e.g. `auto me = self;` outside the block",
                                              name]
                             at:loc];
    }

- (void)blkPushScope
    {
    [[self blkScopes] addObject:[NSMutableDictionary dictionary]];
    }
- (void)blkPopScope
    {
    if ([self blkScopes].count)
        [[self blkScopes] removeLastObject];
    }

/****************************************************************************\
|* Record a binding the capture analysis can see. `type` may be nil
|* (auto — capturable only with an explicit type, so remembered as
|* NSNull). `blockBase` non-nil marks a block-typed binding and names
|* its base class, which is what the call-rewrite keys on.
\****************************************************************************/
- (void)blkBind:(NSString*)name type:(nullable XTType*)type
    {
    if (!name.length || ![self blkScopes].count)
        return;
    NSMutableDictionary* top = [[self blkScopes] lastObject];
    NSMutableDictionary* info = [NSMutableDictionary dictionary];
    info[@"type"] = type ?: (id)[NSNull null];
    // A binding whose type is a pointer to a Blk$… class is a block
    // value; calls through it rewrite to .invoke dispatch.
    if ([type isKindOfClass:[XTPointerType class]])
        {
        XTType* pe = ((XTPointerType*)type).pointeeType;
        if (pe.kind == XTTypeKindClass && [pe.displayName hasPrefix:@"Blk$"])
            {
            info[@"base"] = pe.displayName;
            // The DECLARED parameter names travel with the binding — a bare
            // `b = { body }` inherits b's own names, not whichever
            // declaration first minted this signature.
            if ([self.lastBlockBaseName isEqualToString:pe.displayName] && self.lastBlockParams)
                {
                info[@"params"] = self.lastBlockParams;
                }
            }
        }
    top[name] = info;
    }

/****************************************************************************\
|* v2 (task #29): does this expression yield a block that CARRIES
|* write-back captures? Either the literal's own mk-call, or a binding
|* that was seen holding one. Such a value writes into its creating
|* frame, so it must not outlive it — return and member/element stores
|* are rejected at the sites below.
\****************************************************************************/
- (BOOL)blkIsWbValue:(nullable XTASTNode*)e
    {
    if (!e)
        return NO;
    if ([e isKindOfClass:[XTIdentifierNode class]])
        {
        NSDictionary* info = [self blkLookup:((XTIdentifierNode*)e).identName depth:NULL];
        return [info[@"holdswb"] boolValue];
        }
    if ([e isKindOfClass:[XTMethodCallExprNode class]])
        {
        XTMethodCallExprNode* mc = (XTMethodCallExprNode*)e;
        if (![mc.methodName isEqualToString:@"mk"])
            return NO;
        if (![mc.receiver isKindOfClass:[XTIdentifierNode class]])
            return NO;
        return [self.blkState[@"wbImpls"]
            containsObject:((XTIdentifierNode*)mc.receiver).identName];
        }
    return NO;
    }

- (void)blkMarkHoldsWb:(NSString*)name fromInit:(nullable XTASTNode*)init
    {
    if (![self blkIsWbValue:init])
        return;
    NSDictionary* info = [self blkLookup:name depth:NULL];
    if (info)
        ((NSMutableDictionary*)info)[@"holdswb"] = @YES;
    }

// v2 (task #29): mark the just-bound name as a write-back capture target.
- (void)blkMarkWb:(NSString*)name
    {
    if (!name.length)
        return;
    NSUInteger d = 0;
    NSDictionary* info = [self blkLookup:name depth:&d];
    if (info)
        ((NSMutableDictionary*)info)[@"wb"] = @YES;
    }

// Innermost binding for `name`, plus (out) the scope index it lives at.
/****************************************************************************\
|* In a par body, `self.f` (not a call) where `f` resolves to this class's
|* own ivar binding: the field's name, else nil. A local or parameter named
|* `f` binds in an inner scope without the ivar mark. As the port.
\****************************************************************************/
- (nullable NSString*)parSelfIvar
    {
    NSDictionary* frame = [self blkFrames].lastObject;
    if (![frame[@"par"] boolValue])
        return nil;
    if (![[self peekToken:0].value isEqualToString:@"self"] || [self peekToken:1].type != XTTokenDot
        || [self peekToken:2].type != XTTokenIdentifier || [self peekToken:3].type == XTTokenLParen)
        return nil;
    NSString* f = [self peekToken:2].value;
    NSDictionary* info = [self blkLookup:f depth:NULL];
    return [info[@"ivar"] boolValue] ? f : nil;
    }

/****************************************************************************\
|* Mark the class-scope binding of an ivar as the class's own (parSelfIvar).
\****************************************************************************/
- (void)blkMarkIvar:(NSString*)name
    {
    NSMutableDictionary* top = [[self blkScopes] lastObject];
    NSMutableDictionary* info = top[name];
    if ([info isKindOfClass:[NSMutableDictionary class]])
        info[@"ivar"] = @YES;
    }

- (nullable NSDictionary*)blkLookup:(NSString*)name depth:(NSUInteger*)outDepth
    {
    NSArray* scopes = [self blkScopes];
    for (NSInteger i = (NSInteger)scopes.count - 1; i >= 0; i--)
        {
        NSDictionary* info = scopes[(NSUInteger)i][name];
        if (info)
            {
            if (outDepth)
                *outDepth = (NSUInteger)i;
            return info;
            }
        }
    return nil;
    }

/****************************************************************************\
|* Identifier-use hook, called from the expression parser's
|* XTIdentifierNode creation sites. Inside a block literal's body, a
|* name that resolves OUTSIDE the literal's own scopes is a capture:
|* recorded once, in first-use order, with its declared type. A `par`
|* body's frame is computed from its tree once it is parsed (parFrameWalk);
|* for one, this only says at once what cannot be captured, where the
|* error belongs among the parse's others.
\****************************************************************************/
/****************************************************************************\
|* blkNoteIdentifierUse's errors, which the walk of a lifted loop's copy also
|* says (pfwUse): 0 self or an ivar, 1 a name declared `auto`, 2 a `block:`
|* capture inside a nested block, 3 an ivar the class declares further down
|* (pfwUse only). As the port.
\****************************************************************************/
- (void)blkCaptureError:(NSUInteger)which name:(NSString*)name at:(XTSourceLocation*)loc
    {
    NSString* msg = nil;
    if (which == 0)
        msg = [NSString stringWithFormat:@"a block cannot capture '%@' (v1 captures locals and "
                                         @"parameters only) — copy it into a local first, e.g. "
                                         @"`auto me = self;` outside the block",
                                         name];
    else if (which == 1)
        msg = [NSString stringWithFormat:@"cannot capture '%@': it was declared `auto`, and a capture "
                                         @"needs the declared type at this point — give it an explicit "
                                         @"type",
                                         name];
    else if (which == 3)
        msg = [NSString stringWithFormat:@"a block cannot capture '%@' here: the class declares it further "
                                         @"down, and a capture needs its declaration first — declare it "
                                         @"above this method",
                                         name];
    else
        msg = [NSString stringWithFormat:@"a `block:` capture of '%@' inside a nested block is not "
                                         @"supported (v2) — write-back reaches the enclosing FRAME, "
                                         @"and here the enclosing scope is itself a block",
                                         name];
    [self.diagnostics emitError:msg at:loc];
    }

- (void)blkNoteIdentifierUse:(NSString*)name at:(XTSourceLocation*)loc
    {
    NSMutableArray* frames = [self blkFrames];
    if (!frames.count)
        return;
    NSMutableDictionary* frame = frames.lastObject;
    BOOL isPar = [frame[@"par"] boolValue];
    NSUInteger literalDepth = [frame[@"depth"] unsignedIntegerValue];
    NSUInteger foundDepth = 0;
    NSDictionary* info = [self blkLookup:name depth:&foundDepth];
    if (!info)
        {
        // Not a visible local. `self` (and the enclosing class's ivars)
        // are the v1 restriction — say so rather than letting sema emit
        // "Undefined identifier" from inside a class the user never wrote.
        if ([name isEqualToString:@"self"] || [self blkIsIvar:name])
            [self blkCaptureError:0 name:name at:loc];
        return;
        }
    if (foundDepth >= literalDepth)
        return; // the literal's own local/param
    NSMutableArray* names = frame[@"names"];
    if (!isPar && [names containsObject:name])
        return; // already captured
    id ty = info[@"type"];
    if (ty == [NSNull null])
        {
        [self blkCaptureError:1 name:name at:loc];
        return;
        }
    // v2 (task #29): a `block:`-marked binding captures with write-back —
    // a working copy plus a hidden pointer to the frame slot, stored back
    // at every invocation exit. Sound only while that frame lives, so it
    // does not compose through NESTED literals (the enclosing literal's
    // copy is an ivar, not a frame slot).
    if ([info[@"wb"] boolValue])
        {
        if ([self blkFrames].count > 1)
            {
            [self blkCaptureError:2 name:name at:loc];
            return;
            }
        if (isPar)
            return;
        [frame[@"wb"] addObject:name];
        }
    if (isPar)
        return;
    [names addObject:name];
    frame[@"types"][name] = ty;
    if (info[@"base"])
        frame[@"bases"][name] = info[@"base"];
    }

/****************************************************************************\
|* `auto e = d;` / `auto e = block …{…};` — an auto local has no parsed
|* type, so a block binding is PROPAGATED from the initialiser: a bare
|* identifier copies the source binding; a literal (already desugared to
|* `BlkImpl$N.mk(…)`) reconstructs it from the impl's base class.
\****************************************************************************/
- (void)blkBindAuto:(NSString*)name fromInit:(nullable XTASTNode*)init
    {
    if (!init || !name.length || ![self blkScopes].count)
        return;
    NSDictionary* src = nil;
    if ([init isKindOfClass:[XTIdentifierNode class]])
        {
        src = [self blkLookup:((XTIdentifierNode*)init).identName depth:NULL];
        if (!src[@"base"])
            return;
        }
    else if ([init isKindOfClass:[XTCallExprNode class]])
        {
        // `auto b = makeAdder(5);` — the callee's declared return type, when
        // it is a block, hands the binding to the auto local.
        XTType* rt = self.blkState[@"fnRet"][((XTCallExprNode*)init).calleeName];
        if (![rt isKindOfClass:[XTPointerType class]])
            return;
        XTType* pe = ((XTPointerType*)rt).pointeeType;
        if (pe.kind != XTTypeKindClass || ![pe.displayName hasPrefix:@"Blk$"])
            return;
        NSString* base = pe.displayName;
        NSArray* sig = [self blkBases][base];
        NSMutableDictionary* info = [NSMutableDictionary dictionary];
        info[@"type"] = rt;
        info[@"base"] = base;
        if (sig.count > 1)
            info[@"params"] = sig[1];
        [[self blkScopes] lastObject][name] = info;
        return;
        }
    else if ([init isKindOfClass:[XTMethodCallExprNode class]])
        {
        XTMethodCallExprNode* mc = (XTMethodCallExprNode*)init;
        if (![mc.methodName isEqualToString:@"mk"])
            return;
        if (![mc.receiver isKindOfClass:[XTIdentifierNode class]])
            return;
        NSString* impl = ((XTIdentifierNode*)mc.receiver).identName;
        NSString* base = self.blkState[@"implBase"][impl];
        if (!base)
            return;
        NSArray* sig = [self blkBases][base];
        NSMutableDictionary* info = [NSMutableDictionary dictionary];
        info[@"type"] = [NSNull null];
        info[@"base"] = base;
        if (sig.count > 1)
            info[@"params"] = sig[1];
        [[self blkScopes] lastObject][name] = info;
        return;
        }
    else
        {
        return;
        }
    [[self blkScopes] lastObject][name] = [src mutableCopy];
    }

// ── the `block` gate ──────────────────────────────────────────────────────

/****************************************************************************\
|* YES when the tokens at the cursor begin a block type / literal /
|* declaration: `block` followed by a type-start, or by an identifier
|* (the declared name) followed by a type-start. Deliberately narrow —
|* anything else keeps `block` an ordinary identifier, so existing code
|* using the name does not break (contextual keyword; see the design
|* note for the eventual hardening).
\****************************************************************************/
- (BOOL)blkKeywordAhead
    {
    XTToken* cur = [self currentToken];
    if (cur.type != XTTokenIdentifier || ![cur.value isEqualToString:@"block"])
        return NO;
    XTToken* t1 = [self peekToken:1];
    BOOL t1Type = t1.isTypeKeyword || t1.type == XTTokenVoid || [self.typeTable isTypeName:t1.value];
    if (t1Type)
        return YES;
    if (t1.type != XTTokenIdentifier)
        return NO;
    XTToken* t2 = [self peekToken:2];
    // `block t[2] u32(u32)` — the array declarator sits between the name and
    // the signature, so the token after the name is `[`, not a type.
    if (t2.type == XTTokenLBracket)
        return YES;
    return t2.isTypeKeyword || t2.type == XTTokenVoid || [self.typeTable isTypeName:t2.value];
    }

/****************************************************************************\
|* Sanitize a type's display name into a mangle fragment. `$` cannot
|* appear in a user-written type name, so `u8*` → `u8$P` is collision-
|* free; spaces (from qualified spellings) are dropped.
\****************************************************************************/
static NSString* blkMangleFragment(XTType* ty)
    {
    NSString* s = ty.displayName ?: @"void";
    s = [s stringByReplacingOccurrencesOfString:@"*" withString:@"$P"];
    s = [s stringByReplacingOccurrencesOfString:@"@" withString:@"$P"];
    s = [s stringByReplacingOccurrencesOfString:@" " withString:@""];
    s = [s stringByReplacingOccurrencesOfString:@":" withString:@"$q"];
    return s;
    }

/****************************************************************************\
|* Parse `block [name] RET ( params )` from the keyword. Returns the
|* variable TYPE — a pointer to the per-signature base class — and
|* stashes the declared name / parameter nodes / base name for the
|* caller (declaration, parameter and literal sites all want them).
|* The base class itself is synthesised at most once per signature.
\****************************************************************************/
- (nullable XTType*)blkParseTypeHeader
    {
    XTSourceLocation* loc = [self currentLocation];
    [self advance]; // consume `block`
    self.lastBlockDeclName = nil;
    self.lastBlockBaseName = nil;
    self.lastBlockParams = nil;
    self.lastBlockRet = nil;

    // Held LOCALLY until the end: the nested parseType calls below clear
    // the stash on entry (they must — see parseType), so stamping early
    // would lose the name to our own recursion.
    NSString* declName = nil;
    XTToken* maybeName = [self currentToken];
    // A name that also names a type is still the name when a type follows it
    // (`callback entry void(void)`, the target's libc declaring `struct
    // entry`): the return type is followed by '('. As the port.
    XTToken* afterName = [self peekToken:1];
    BOOL typeFollows = afterName.isTypeKeyword || (afterName.type == XTTokenIdentifier && [self.typeTable isTypeName:afterName.value]);
    if (maybeName.type == XTTokenIdentifier && !maybeName.isTypeKeyword && (![self.typeTable isTypeName:maybeName.value] || typeFollows))
        {
        declName = maybeName.value;
        [self advance];
        }

    // `block t[2] u32(u32 n)` — an array of blocks, the declarator bound to
    // the NAME as C puts it. Same addition as `callback`'s, and made at the
    // same time deliberately: the two headers are one grammar, and a shape
    // legal in one and not the other is the kind of difference nobody
    // discovers until they hit it. private:docs/bugs/074.
    BOOL isArray = NO;
    NSUInteger arrayCount = 0;
    if (declName && [self match:XTTokenLBracket])
        {
        isArray = YES;
        if (![self check:XTTokenRBracket])
            {
            XTASTNode* sizeExpr = [self parseExpression];
            arrayCount = [self resolveArraySizeExpr:sizeExpr];
            }
        [self expect:XTTokenRBracket];
        }

    XTType* ret = nil;
    if ([self check:XTTokenVoid] && [self peekToken:1].type == XTTokenLParen)
        {
        [self advance];
        ret = [XTType voidType];
        }
    else
        {
        ret = [self parseType];
        }
    if (!ret)
        return nil;

    if (![self match:XTTokenLParen])
        {
        [self.diagnostics emitError:@"expected '(' after a block's return type"
                                 at:loc];
        return nil;
        }
    NSMutableArray<XTParamNode*>* params = [NSMutableArray array];
    if ([self check:XTTokenVoid] && [self peekToken:1].type == XTTokenRParen)
        {
        [self advance];
        }
    else if (![self check:XTTokenRParen])
        {
        NSUInteger idx = 0;
        while (![self check:XTTokenRParen] && ![self check:XTTokenEOF])
            {
            self.lastBlockDeclName = nil;
            XTType* pt = [self parseType];
            if (!pt)
                return nil;
            // A block parameter names itself inside its header
            // (`block f u32(u32)`, #1622), as a block parameter of a function
            // does.
            NSString* inner = self.lastBlockDeclName;
            NSString* pname = [NSString stringWithFormat:@"p%lu", (unsigned long)idx];
            if ([self check:XTTokenIdentifier])
                {
                pname = [self advance].value;
                }
            else if (inner.length)
                {
                pname = inner;
                }
            [params addObject:[[XTParamNode alloc] initWithType:pt
                                                           name:pname
                                                       location:loc]];
            idx++;
            if (![self match:XTTokenComma])
                break;
            }
        }
    [self expect:XTTokenRParen];

    // Mangle + base marker registration (idempotent per signature).
    NSMutableString* mangled = [NSMutableString stringWithString:@"Blk"];
    [mangled appendFormat:@"$%@", blkMangleFragment(ret)];
    for (XTParamNode* p in params)
        [mangled appendFormat:@"$%@", blkMangleFragment(p.paramType)];

    XTType* marker = [self.typeTable typeForName:mangled];
    if (!marker || marker.kind != XTTypeKindClass)
        {
        marker = [[XTType alloc] initWithKind:XTTypeKindClass displayName:mangled];
        [self.typeTable registerType:marker forName:mangled];
        }
    if (![self blkBases][mangled])
        {
        [self blkBases][(NSString*)mangled] = @[ ret, [params copy] ];
        NSString* ff = [self previousToken].location.filename;
        if (ff.length)
            self.blkState[@"firstFile"][(NSString*)mangled] = ff;
        if ([self previousToken].location)
            self.blkState[@"firstAt"][(NSString*)mangled] = [self previousToken].location;
        }

    self.lastBlockDeclName = declName;
    self.lastBlockBaseName = mangled;
    self.lastBlockParams = params;
    self.lastBlockRet = ret;
    XTType* bt = [XTPointerType pointerToType:marker];
    if (isArray)
        bt = [XTArrayType arrayOfType:bt count:arrayCount];
    return bt;
    }

// ── synthesis ─────────────────────────────────────────────────────────────

// `return (RET)0;` — the base class's placeholder body. A cast keeps one
// shape for every return type; void gets a bare empty body instead, and a
// value no cast of 0 makes (a class instance held by value, a tensor, a
// struct) `RET r; return r;` (#2119).
- (XTBlockNode*)blkDefaultBodyForRet:(XTType*)ret at:(XTSourceLocation*)loc
    {
    if (ret.kind == XTTypeKindVoid)
        {
        return [[XTBlockNode alloc] initWithStatements:@[] location:loc];
        }
    if ((ret.kind == XTTypeKindClass && ![ret isKindOfClass:[XTPointerType class]]) || ret.kind == XTTypeKindStruct)
        {
        XTVariableDeclNode* r = [[XTVariableDeclNode alloc] initWithName:@"r" type:ret initialiser:nil location:loc];
        XTReturnNode* back = [[XTReturnNode alloc] initWithValues:@[ [[XTIdentifierNode alloc] initWithName:@"r" location:loc] ]
                                                         location:loc];
        return [[XTBlockNode alloc] initWithStatements:@[ r, back ] location:loc];
        }
    XTASTNode* zero = [[XTLiteralIntNode alloc] initWithValue:0 location:loc];
    XTASTNode* cast = [[XTCastExprNode alloc] initWithType:ret
                                                   operand:zero
                                                  location:loc];
    XTReturnNode* r = [[XTReturnNode alloc] initWithValues:@[ cast ] location:loc];
    return [[XTBlockNode alloc] initWithStatements:@[ r ] location:loc];
    }

/****************************************************************************\
|* Synthesise the base class for every signature seen this parse.
|* Called once, from parse's end; sorted by name so the emitted order
|* is a function of the program text alone.
\****************************************************************************/
- (NSArray<XTASTNode*>*)blkSynthesisedDeclsAt:(XTSourceLocation*)loc
    {
    NSMutableArray<XTASTNode*>* out = [NSMutableArray array];
    NSArray* names = [[self blkBases].allKeys
        sortedArrayUsingSelector:@selector(compare:)];
    for (NSString* name in names)
        {
        NSArray* sig = [self blkBases][name];
        XTType* ret = sig[0];
        // Where the signature was first named, so that what is said about
        // the base class points there, not at the end of the parse.
        XTSourceLocation* at = self.blkState[@"firstAt"][name] ?: loc;
        NSArray<XTParamNode*>* declared = sig[1];
        // The base's params use positional names — a signature is shared by
        // every literal of that shape, so the user's names cannot appear here.
        NSMutableArray<XTParamNode*>* params = [NSMutableArray array];
        for (NSUInteger i = 0; i < declared.count; i++)
            {
            XTParamNode* d = declared[i];
            [params addObject:[[XTParamNode alloc]
                                  initWithType:d.paramType
                                          name:[NSString stringWithFormat:@"p%lu", (unsigned long)i]
                                      location:at]];
            }
        XTMethodDeclNode* invoke = [[XTMethodDeclNode alloc]
            initWithName:@"invoke"
             returnTypes:@[ ret ]
              parameters:params
                isStatic:NO
               isVarArgs:NO
                    body:[self blkDefaultBodyForRet:ret at:at]
                location:at];
        XTClassDeclNode* base = [[XTClassDeclNode alloc]
             initWithName:name
               parentName:nil
            protocolNames:@[]
                    ivars:@[]
                  methods:@[ invoke ]
                 location:at];
        [out addObject:base];
        }
    [out addObjectsFromArray:[self blkClasses]];
    return out;
    }

/****************************************************************************\
|* Parse a literal's body and synthesise its impl class. The header has
|* already been parsed (stashes hold the signature); the cursor sits on
|* `{`. Returns the replacement expression: `BlkImpl$N.mk(captures…)`.
\****************************************************************************/
- (nullable XTASTNode*)blkParseLiteralBodyWithBase:(NSString*)baseName
                                               ret:(XTType*)ret
                                            params:(NSArray<XTParamNode*>*)params
                                          selfName:(nullable NSString*)selfName
                                                at:(XTSourceLocation*)loc
    {
    NSUInteger counter = [self.blkState[@"counter"] unsignedIntegerValue];
    self.blkState[@"counter"] = @(counter + 1);
    NSString* implName = [self generatedName:@"BlkImpl$" at:loc par:NO];
    if (!self.blkState[@"implBase"])
        self.blkState[@"implBase"] = [NSMutableDictionary dictionary];
    self.blkState[@"implBase"][implName] = baseName;

    // Register the impl's class marker so `new $BlkImplN()` resolves.
    XTType* implMarker = [[XTType alloc] initWithKind:XTTypeKindClass
                                          displayName:implName];
    [self.typeTable registerType:implMarker forName:implName];

    // Capture frame + a scope holding the literal's own params (and, for a
    // named literal, its own name — self-reference dispatches on `self`).
    NSMutableDictionary* frame = [NSMutableDictionary dictionary];
    frame[@"depth"] = @([self blkScopes].count);
    frame[@"names"] = [NSMutableArray array];
    frame[@"types"] = [NSMutableDictionary dictionary];
    frame[@"bases"] = [NSMutableDictionary dictionary];
    frame[@"wb"] = [NSMutableSet set];
    frame[@"selfName"] = selfName ?: (id)[NSNull null];
    [[self blkFrames] addObject:frame];
    [self blkPushScope];
    for (XTParamNode* p in params)
        [self blkBind:p.paramName type:p.paramType];

    XTBlockNode* body = (XTBlockNode*)[self parseBlock];

    [self blkPopScope];
    [[self blkFrames] removeLastObject];

    NSArray<NSString*>* capNames = frame[@"names"];
    NSDictionary* capTypes = frame[@"types"];
    NSDictionary* capBases = frame[@"bases"];
    NSSet* wbSet = frame[@"wb"];
    // Write-back captures, in capture order (v2, task #29).
    NSMutableArray<NSString*>* wbNames = [NSMutableArray array];
    for (NSString* cn in capNames)
        if ([wbSet containsObject:cn])
            [wbNames addObject:cn];

    // A capture that is itself a block passes through as its base-class
    // pointer — the ivar's type is the same marker pointer. A write-back
    // capture adds a hidden `T*` beside its working copy: `name$wb` ($ is
    // unspellable in source, and these names are never lexed).
    NSMutableArray<XTVariableDeclNode*>* ivars = [NSMutableArray array];
    for (NSString* cn in capNames)
        {
        [ivars addObject:[[XTVariableDeclNode alloc]
                             initWithName:cn
                                     type:capTypes[cn]
                              initialiser:nil
                                 location:loc]];
        }
    for (NSString* wn in wbNames)
        {
        [ivars addObject:[[XTVariableDeclNode alloc]
                             initWithName:[wn stringByAppendingString:@"$wb"]
                                     type:[XTPointerType pointerToType:capTypes[wn]]
                              initialiser:nil
                                 location:loc]];
        }
    (void)capBases;

    NSMutableArray<XTMethodDeclNode*>* methods = [NSMutableArray array];

    // _set(v0…, w0…): ivar stores — values, then write-back pointers.
    if (capNames.count)
        {
        NSMutableArray<XTParamNode*>* sp = [NSMutableArray array];
        NSMutableArray<XTASTNode*>* stores = [NSMutableArray array];
        for (NSUInteger i = 0; i < capNames.count; i++)
            {
            NSString* cn = capNames[i];
            NSString* vn = [NSString stringWithFormat:@"v%lu", (unsigned long)i];
            [sp addObject:[[XTParamNode alloc] initWithType:capTypes[cn]
                                                       name:vn
                                                   location:loc]];
            XTASTNode* lhs = [[XTIdentifierNode alloc] initWithName:cn location:loc];
            XTASTNode* rhs = [[XTIdentifierNode alloc] initWithName:vn location:loc];
            XTASTNode* as = [[XTAssignExprNode alloc] initWithOp:XTAssignOpAssign
                                                             lhs:lhs
                                                             rhs:rhs
                                                        location:loc];
            [stores addObject:[[XTExpressionStatementNode alloc]
                                  initWithExpression:as
                                            location:loc]];
            }
        for (NSUInteger i = 0; i < wbNames.count; i++)
            {
            NSString* wn = wbNames[i];
            NSString* pn = [NSString stringWithFormat:@"w%lu", (unsigned long)i];
            [sp addObject:[[XTParamNode alloc]
                              initWithType:[XTPointerType pointerToType:capTypes[wn]]
                                      name:pn
                                  location:loc]];
            XTASTNode* lhs = [[XTIdentifierNode alloc]
                initWithName:[wn stringByAppendingString:@"$wb"]
                    location:loc];
            XTASTNode* rhs = [[XTIdentifierNode alloc] initWithName:pn location:loc];
            XTASTNode* as = [[XTAssignExprNode alloc] initWithOp:XTAssignOpAssign
                                                             lhs:lhs
                                                             rhs:rhs
                                                        location:loc];
            [stores addObject:[[XTExpressionStatementNode alloc]
                                  initWithExpression:as
                                            location:loc]];
            }
        XTBlockNode* setBody = [[XTBlockNode alloc] initWithStatements:stores
                                                              location:loc];
        [methods addObject:[[XTMethodDeclNode alloc]
                               initWithName:@"_set"
                                returnTypes:@[ [XTType voidType] ]
                                 parameters:sp
                                   isStatic:NO
                                  isVarArgs:NO
                                       body:setBody
                                   location:loc]];
        }

    // invoke override: the literal's body, verbatim — prefixed, when there
    // are write-back captures, with ONE synthesised defer that stores every
    // working copy back through its pointer. A defer runs on every exit,
    // the throw-unwind path included, which is exactly §4's contract.
    XTASTNode* invokeBody = body;
    if (wbNames.count)
        {
        NSMutableArray<XTASTNode*>* wbStores = [NSMutableArray array];
        for (NSString* wn in wbNames)
            {
            XTASTNode* ptr = [[XTIdentifierNode alloc]
                initWithName:[wn stringByAppendingString:@"$wb"]
                    location:loc];
            XTASTNode* deref = [[XTUnaryExprNode alloc]
                initWithOp:XTUnaryOpDeref
                   operand:ptr
                  location:loc];
            XTASTNode* val = [[XTIdentifierNode alloc] initWithName:wn location:loc];
            XTASTNode* as = [[XTAssignExprNode alloc] initWithOp:XTAssignOpAssign
                                                             lhs:deref
                                                             rhs:val
                                                        location:loc];
            [wbStores addObject:[[XTExpressionStatementNode alloc]
                                    initWithExpression:as
                                              location:loc]];
            }
        XTBlockNode* dBody = [[XTBlockNode alloc] initWithStatements:wbStores
                                                            location:loc];
        XTDeferNode* d = [[XTDeferNode alloc] initWithBody:dBody location:loc];
        NSMutableArray<XTASTNode*>* stmts = [NSMutableArray arrayWithObject:d];
        [stmts addObjectsFromArray:((XTBlockNode*)body).statements];
        invokeBody = [[XTBlockNode alloc] initWithStatements:stmts location:loc];
        }
    [methods addObject:[[XTMethodDeclNode alloc]
                           initWithName:@"invoke"
                            returnTypes:@[ ret ]
                             parameters:params
                               isStatic:NO
                              isVarArgs:NO
                                   body:invokeBody
                               location:loc]];

        // static mk(c0…, p0…) → base*: new + _set + return (upcast).
        {
        NSMutableArray<XTParamNode*>* mp = [NSMutableArray array];
        NSMutableArray<XTASTNode*>* mkArgs = [NSMutableArray array];
        for (NSUInteger i = 0; i < capNames.count; i++)
            {
            NSString* cn = capNames[i];
            NSString* an = [NSString stringWithFormat:@"c%lu", (unsigned long)i];
            [mp addObject:[[XTParamNode alloc] initWithType:capTypes[cn]
                                                       name:an
                                                   location:loc]];
            [mkArgs addObject:[[XTIdentifierNode alloc] initWithName:an location:loc]];
            }
        for (NSUInteger i = 0; i < wbNames.count; i++)
            {
            NSString* wn = wbNames[i];
            NSString* an = [NSString stringWithFormat:@"p%lu", (unsigned long)i];
            [mp addObject:[[XTParamNode alloc]
                              initWithType:[XTPointerType pointerToType:capTypes[wn]]
                                      name:an
                                  location:loc]];
            [mkArgs addObject:[[XTIdentifierNode alloc] initWithName:an location:loc]];
            }
        XTType* baseMarker = [self.typeTable typeForName:baseName];
        XTType* basePtr = [XTPointerType pointerToType:baseMarker];
        XTType* implPtr = [XTPointerType pointerToType:implMarker];

        NSMutableArray<XTASTNode*>* stmts = [NSMutableArray array];
        XTASTNode* newE = [[XTNewExprNode alloc] initWithClassName:implName
                                                         arguments:@[]
                                                          location:loc];
        [stmts addObject:[[XTVariableDeclNode alloc] initWithName:@"t"
                                                             type:implPtr
                                                      initialiser:newE
                                                         location:loc]];
        if (capNames.count)
            {
            XTASTNode* recv = [[XTIdentifierNode alloc] initWithName:@"t" location:loc];
            XTASTNode* setCall = [[XTMethodCallExprNode alloc]
                initWithReceiver:recv
                      methodName:@"_set"
                       arguments:mkArgs
                        location:loc];
            [stmts addObject:[[XTExpressionStatementNode alloc]
                                 initWithExpression:setCall
                                           location:loc]];
            }
        XTASTNode* tRef = [[XTIdentifierNode alloc] initWithName:@"t" location:loc];
        [stmts addObject:[[XTReturnNode alloc] initWithValues:@[ tRef ] location:loc]];
        XTBlockNode* mkBody = [[XTBlockNode alloc] initWithStatements:stmts
                                                             location:loc];
        [methods addObject:[[XTMethodDeclNode alloc]
                               initWithName:@"mk"
                                returnTypes:@[ basePtr ]
                                 parameters:mp
                                   isStatic:YES
                                  isVarArgs:NO
                                       body:mkBody
                                   location:loc]];
        }

    XTClassDeclNode* impl = [[XTClassDeclNode alloc]
         initWithName:implName
           parentName:baseName
        protocolNames:@[]
                ivars:ivars
              methods:methods
             location:loc];
    [[self blkClasses] addObject:impl];

    // The replacement expression. Capture args are USES of the captured
    // names — when this literal sits inside an OUTER literal, those uses
    // must register with the outer frame too (nothing "parses" them).
    // Write-back captures also pass `&name`: an ordinary address-of, so
    // the frame slot is pinned by the machinery user code already uses.
    NSMutableArray<XTASTNode*>* args = [NSMutableArray array];
    for (NSString* cn in capNames)
        {
        [args addObject:[[XTIdentifierNode alloc] initWithName:cn location:loc]];
        [self blkNoteIdentifierUse:cn at:loc];
        }
    for (NSString* wn in wbNames)
        {
        XTASTNode* slot = [[XTIdentifierNode alloc] initWithName:wn location:loc];
        XTASTNode* addr = [[XTUnaryExprNode alloc] initWithOp:XTUnaryOpAddrOf
                                                      operand:slot
                                                     location:loc];
        addr.srcFacts |= XTSrcSynth;
        [args addObject:addr];
        }
    if (wbNames.count)
        {
        if (!self.blkState[@"wbImpls"])
            self.blkState[@"wbImpls"] = [NSMutableSet set];
        [self.blkState[@"wbImpls"] addObject:implName];
        }
    XTASTNode* cls = [[XTIdentifierNode alloc] initWithName:implName location:loc];
    cls.srcFacts |= XTSrcSynth;
    XTASTNode* mkCall = [[XTMethodCallExprNode alloc] initWithReceiver:cls
                                                            methodName:@"mk"
                                                             arguments:args
                                                              location:loc];
    [self pfwRegister:mkCall body:body params:params noted:nil kind:0 plain:nil];
    return mkCall;
    }

/****************************************************************************\
|* A full literal in expression position: `block [name] RET(params) { … }`.
|* The caller has verified blkKeywordAhead.
\****************************************************************************/
- (nullable XTASTNode*)blkParseLiteralExpression
    {
    XTSourceLocation* loc = [self currentLocation];
    if (![self blkParseTypeHeader])
        return nil;
    NSString* name = self.lastBlockDeclName;
    NSString* base = self.lastBlockBaseName;
    NSArray<XTParamNode*>* params = self.lastBlockParams;
    XTType* ret = self.lastBlockRet;
    if (![self checkBlockOpen])
        {
        [self.diagnostics emitError:@"expected '{' to open the block's body "
                                    @"(a bare block type is not an expression)"
                                 at:loc];
        return nil;
        }
    return [self blkParseLiteralBodyWithBase:base
                                         ret:ret
                                      params:params
                                    selfName:name
                                          at:loc];
    }



NS_ASSUME_NONNULL_END

#pragma mark - par blocks (CPU path)

/****************************************************************************\
|* Two index expressions alike: names, integer literals, casts, binary
|* operators and element reads, of the same shape. Mirrored in the port.
\****************************************************************************/
static BOOL parSameIndex(XTASTNode* a, XTASTNode* b)
    {
    if (!a || !b || [a class] != [b class])
        return NO;
    if ([a isKindOfClass:[XTIdentifierNode class]])
        return [((XTIdentifierNode*)a).identName isEqualToString:((XTIdentifierNode*)b).identName];
    if ([a isKindOfClass:[XTLiteralIntNode class]])
        return ((XTLiteralIntNode*)a).intValue == ((XTLiteralIntNode*)b).intValue;
    if ([a isKindOfClass:[XTCastExprNode class]])
        return [((XTCastExprNode*)a).castType.displayName isEqualToString:((XTCastExprNode*)b).castType.displayName]
               && parSameIndex(((XTCastExprNode*)a).operand, ((XTCastExprNode*)b).operand);
    if ([a isKindOfClass:[XTBinaryExprNode class]])
        return ((XTBinaryExprNode*)a).op == ((XTBinaryExprNode*)b).op
               && parSameIndex(((XTBinaryExprNode*)a).left, ((XTBinaryExprNode*)b).left)
               && parSameIndex(((XTBinaryExprNode*)a).right, ((XTBinaryExprNode*)b).right);
    if ([a isKindOfClass:[XTSubscriptExprNode class]])
        return parSameIndex(((XTSubscriptExprNode*)a).base, ((XTSubscriptExprNode*)b).base)
               && parSameIndex(((XTSubscriptExprNode*)a).index, ((XTSubscriptExprNode*)b).index);
    return NO;
    }

/****************************************************************************\
|* Whether t is an array op can reduce into (:reduce(op t[])): one dimension
|* of integers, of a size known when the program is built, op one of + | & ^.
|* The recogniser asks before it lifts a loop with an array reduction.
\****************************************************************************/
- (BOOL)parArrReducible:(nullable XTType*)t op:(NSString*)op
    {
    return parArrCode(t, op) != 0;
    }

/****************************************************************************\
|* `a[k] op= x`, `a[k]++`, or `a[k] = a[k] op x` with the same index, op one
|* of + | & ^, in a `par` body is counted under "<op><a>", once per use of a,
|* so an array reduction (:reduce(+ a[])) can check that the body uses a in no
|* other way (pfwUpdate). The key, with the uses of a it makes in *uses; nil
|* when the assignment is no such update.
\****************************************************************************/
// An array reduction's min or max update (#143): `if (x < h[k]) h[k] = x;`
// (or `h[k] > x`, `x > h[k]`, `h[k] < x`, with <= or >= alike), no else, the
// assignment the whole body, x and the index alike on both sides. The key
// "min<h>" or "max<h>" (two uses of h), else nil. Mirrored in the port
// (parMinMaxKey).
NSString* _Nullable parMinMaxKey(XTASTNode* _Nullable node)
    {
    if (![node isKindOfClass:[XTIfNode class]])
        return nil;
    XTIfNode* n = (XTIfNode*)node;
    if (n.elseBlock)
        return nil;
    XTASTNode* s = n.thenBlock;
    if ([s isKindOfClass:[XTBlockNode class]] && ((XTBlockNode*)s).statements.count == 1)
        s = ((XTBlockNode*)s).statements[0];
    if ([s isKindOfClass:[XTExpressionStatementNode class]])
        s = ((XTExpressionStatementNode*)s).expression;
    if (![n.condition isKindOfClass:[XTBinaryExprNode class]] || ![s isKindOfClass:[XTAssignExprNode class]]
        || ((XTAssignExprNode*)s).assignOp != XTAssignOpAssign)
        return nil;
    XTBinaryExprNode* c = (XTBinaryExprNode*)n.condition;
    BOOL lt = c.op == XTBinaryOpLt || c.op == XTBinaryOpLe;
    BOOL gt = c.op == XTBinaryOpGt || c.op == XTBinaryOpGe;
    if (!lt && !gt)
        return nil;
    XTASTNode* t = ((XTAssignExprNode*)s).lhs;
    XTASTNode* x = ((XTAssignExprNode*)s).rhs;
    if (![t isKindOfClass:[XTSubscriptExprNode class]]
        || ![((XTSubscriptExprNode*)t).base isKindOfClass:[XTIdentifierNode class]])
        return nil;
    // Which side of the test is the element: h[k] cmp x, or x cmp h[k].
    BOOL elemLeft = parSameIndex(c.left, t) && parSameIndex(c.right, x);
    BOOL elemRight = parSameIndex(c.right, t) && parSameIndex(c.left, x);
    if (elemLeft == elemRight)
        return nil;
    // x < h[k] or h[k] > x: the smaller x is kept, a min.
    BOOL isMin = elemRight ? lt : gt;
    return [(isMin ? @"min" : @"max") stringByAppendingString:((XTIdentifierNode*)((XTSubscriptExprNode*)t).base).identName];
    }

NSString* _Nullable parUpdateKey(XTASTNode* _Nullable target, XTAssignOp aop, XTASTNode* _Nullable rhs, NSUInteger* uses)
    {
    if (![target isKindOfClass:[XTSubscriptExprNode class]])
        return nil;
    XTASTNode* base = ((XTSubscriptExprNode*)target).base;
    if (![base isKindOfClass:[XTIdentifierNode class]])
        return nil;
    NSString* name = ((XTIdentifierNode*)base).identName;
    NSString* c = aop == XTAssignOpAdd ? @"+" : aop == XTAssignOpBitOr ? @"|" : aop == XTAssignOpBitAnd ? @"&"
                  : aop == XTAssignOpBitXor ? @"^" : nil;
    *uses = 1;
    if (aop == XTAssignOpAssign && [rhs isKindOfClass:[XTBinaryExprNode class]])
        {
        XTBinaryExprNode* b = (XTBinaryExprNode*)rhs;
        XTASTNode* l = b.left;
        if ([l isKindOfClass:[XTSubscriptExprNode class]]
            && [((XTSubscriptExprNode*)l).base isKindOfClass:[XTIdentifierNode class]]
            && [((XTIdentifierNode*)((XTSubscriptExprNode*)l).base).identName isEqualToString:name]
            && parSameIndex(((XTSubscriptExprNode*)l).index, ((XTSubscriptExprNode*)target).index))
            {
            c = b.op == XTBinaryOpAdd ? @"+" : b.op == XTBinaryOpBitOr ? @"|" : b.op == XTBinaryOpBitAnd ? @"&"
                : b.op == XTBinaryOpBitXor ? @"^" : nil;
            *uses = 2;
            }
        }
    if (!c)
        return nil;
    return [c stringByAppendingString:name];
    }

/****************************************************************************\
|* The name an element access is rooted at: `a` for a[i], a[i][j], a[i].f.
\****************************************************************************/
NSString* _Nullable parRootName(XTASTNode* _Nullable n)
    {
    while (n)
        {
        if ([n isKindOfClass:[XTIdentifierNode class]])
            return ((XTIdentifierNode*)n).identName;
        if ([n isKindOfClass:[XTSubscriptExprNode class]])
            n = ((XTSubscriptExprNode*)n).base;
        else if ([n isKindOfClass:[XTMemberAccessNode class]] && !((XTMemberAccessNode*)n).isArrow)
            n = ((XTMemberAccessNode*)n).base;
        else
            return nil;
        }
    return nil;
    }

/****************************************************************************\
|* The innermost capture frame when it is a `par :grid` body's, else nil. A
|* block literal inside the body has its own frame, so a `return` there is
|* the literal's.
\****************************************************************************/
- (nullable NSMutableDictionary*)parGridFrame
    {
    NSMutableDictionary* frame = [self blkFrames].lastObject;
    return frame[@"grid"] ? frame : nil;
    }

/****************************************************************************\
|* `par.x`, `par.y`, `par.z`, `par.width`, `par.height`, `par.depth` in a
|* `par :grid` body, at the current token: consumed and returned as the name
|* the desugaring declares. Anything else is left alone (nil).
\****************************************************************************/
- (nullable XTASTNode*)parGridMemberAt:(XTSourceLocation*)loc
    {
    NSMutableDictionary* frame = [self parGridFrame];
    if (!frame || ![[self currentToken].value isEqualToString:@"par"] || [self peekToken:1].type != XTTokenDot
        || [self peekToken:2].type != XTTokenIdentifier)
        return nil;
    NSString* m = [self peekToken:2].value;
    NSDictionary* names = @{@"x" : @"par$x", @"y" : @"par$y", @"z" : @"par$z",
                            @"width" : @"par$w", @"height" : @"par$h", @"depth" : @"par$d"};
    NSString* n = names[m];
    if (!n)
        {
        [self.diagnostics emitError:[NSString stringWithFormat:@"a 'par :grid' body has par.x, par.y, par.z, "
                                                                 "par.width, par.height and par.depth, not par.%@", m]
                                 at:loc];
        n = @"par$x"; // parsing goes on as if it were par.x
        }
    [self advance];
    [self advance];
    [self advance];
    XTASTNode* gn = [[XTIdentifierNode alloc] initWithName:n location:loc];
    gn.srcFacts |= XTSrcSynth;
    return gn;
    }

// Loops and switches entered inside a `par :grid` body, for parGridReturn: and
// parGridBreakAt:.
- (void)parGridLoop:(int)delta
    {
    NSMutableDictionary* frame = [self parGridFrame];
    if (frame)
        frame[@"loops"] = @([(NSNumber*)frame[@"loops"] intValue] + delta);
    }

- (void)parGridSwitch:(int)delta
    {
    NSMutableDictionary* frame = [self parGridFrame];
    if (frame)
        frame[@"switches"] = @([(NSNumber*)frame[@"switches"] intValue] + delta);
    }

/****************************************************************************\
|* A `break` outside every loop and switch of a `par :grid` body would end the
|* whole chunk of work items, not this one; `return` is what ends a work item.
\****************************************************************************/
- (void)parGridBreakAt:(XTSourceLocation*)loc
    {
    NSMutableDictionary* frame = [self parGridFrame];
    if (frame && [(NSNumber*)frame[@"loops"] intValue] == 0 && [(NSNumber*)frame[@"switches"] intValue] == 0)
        [self.diagnostics emitError:@"'break' would leave the 'par :grid' body; 'return' ends a work item" at:loc];
    }

/****************************************************************************\
|* `return;` in a `par :grid` body ends the work item: the body runs inside the
|* loop over the grid's points, so it becomes `continue`. Inside a loop of the
|* body's own that `continue` would go to that loop instead, so it is refused
|* there.
\****************************************************************************/
- (nullable XTASTNode*)parGridReturn:(XTReturnNode*)ret
    {
    NSMutableDictionary* frame = [self parGridFrame];
    if (!frame)
        return ret;
    if (ret.values.count)
        {
        [self.diagnostics emitError:@"a 'par :grid' body returns no value: 'return;' ends the work item"
                                 at:ret.location];
        return ret;
        }
    if ([(NSNumber*)frame[@"loops"] intValue] > 0)
        {
        [self.diagnostics emitError:@"'return' inside a loop of a 'par :grid' body: 'break' out of the loop "
                                     "and return after it"
                                 at:ret.location];
        return ret;
        }
    return [[XTContinueNode alloc] initWithLocation:ret.location];
    }

/****************************************************************************\
|* A `par :grid(w, h[, d])` body as the loop form: one loop over the w*h*d
|* points, x fastest, with the point and the grid's size declared at the top
|* of each work item (only those the body uses). The sizes are evaluated once,
|* before the block, into locals the body captures: returned for the site to
|* declare first. A block without :grid is left alone (and gets no
|* declarations).
\****************************************************************************/
// Whether the tree under obj writes the name n: an assignment, a tuple
// assignment's target, an increment or decrement, its address taken, or a
// local or parameter of that name. As the port's parGridNameWritten.
static BOOL parGridWrites(id obj, NSString* n)
    {
    if (!obj)
        return NO;
    BOOL (^isN)(id) = ^BOOL(id t) {
      return [t isKindOfClass:[XTIdentifierNode class]] && [((XTIdentifierNode*)t).identName isEqualToString:n];
    };
    if ([obj isKindOfClass:[XTVariableDeclNode class]] && [((XTVariableDeclNode*)obj).varName isEqualToString:n])
        return YES;
    if ([obj isKindOfClass:[XTParamNode class]] && [((XTParamNode*)obj).paramName isEqualToString:n])
        return YES;
    if ([obj isKindOfClass:[XTAssignExprNode class]] && isN(((XTAssignExprNode*)obj).lhs))
        return YES;
    if ([obj isKindOfClass:[XTPostfixExprNode class]] && isN(((XTPostfixExprNode*)obj).operand))
        return YES;
    if ([obj isKindOfClass:[XTUnaryExprNode class]])
        {
        XTUnaryExprNode* u = (XTUnaryExprNode*)obj;
        if ((u.op == XTUnaryOpPreInc || u.op == XTUnaryOpPreDec || u.op == XTUnaryOpAddrOf) && isN(u.operand))
            return YES;
        }
    if ([obj isKindOfClass:[XTTupleAssignNode class]])
        for (XTASTNode* t in ((XTTupleAssignNode*)obj).targets)
            if (isN(t))
                return YES;
    __block BOOL found = NO;
    XTASTEachChild(obj, ^(id c) {
      if (!found && parGridWrites(c, n))
          found = YES;
    });
    return found;
    }

// A grid size written as a captured u32 the body only reads: the body's uses
// of the name become the grid's own size (#776). As the port.
static void parGridSizeAlias(XTBlockNode* body, XTASTNode* size, NSString* sizeVar, NSDictionary* types)
    {
    if (![size isKindOfClass:[XTIdentifierNode class]] || !types)
        return;
    NSString* n = ((XTIdentifierNode*)size).identName;
    XTType* t = types[n];
    if (!t || ![t.displayName isEqualToString:@"u32"] || parGridWrites(body, n))
        return;
    XTASTRename(body, n, sizeVar);
    }

- (NSArray<XTASTNode*>*)parGridLoopFor:(XTBlockNode* _Nonnull* _Nonnull)bodyRef
                                 frame:(NSDictionary*)frame
                                    at:(XTSourceLocation*)loc
    {
    NSArray<XTASTNode*>* grid = frame[@"grid"];
    if (!grid)
        return @[];
    NSSet* used = frame[@"gridUsed"];
    XTType* u32T = [self.typeTable typeForName:@"u32"];
    XTType* i64T = [self.typeTable typeForName:@"i64"];
    XTASTNode* (^ident)(NSString*) = ^XTASTNode*(NSString* n) {
      return [[XTIdentifierNode alloc] initWithName:n location:loc];
    };
    XTASTNode* (^cast)(XTType*, XTASTNode*) = ^XTASTNode*(XTType* t, XTASTNode* e) {
      return [[XTCastExprNode alloc] initWithType:t operand:e location:loc];
    };
    XTASTNode* (^bin)(XTBinaryOp, XTASTNode*, XTASTNode*) = ^XTASTNode*(XTBinaryOp op, XTASTNode* l, XTASTNode* r) {
      return [[XTBinaryExprNode alloc] initWithOp:op left:l right:r location:loc];
    };
    XTASTNode* (^decl)(NSString*, XTASTNode*) = ^XTASTNode*(NSString* n, XTASTNode* e) {
      return [[XTVariableDeclNode alloc] initWithName:n type:u32T initialiser:e location:loc];
    };

    // The sizes, in the order the captures list them: width, height, depth.
    BOOL hasD = grid.count == 3;
    NSMutableArray<XTASTNode*>* decls = [NSMutableArray array];
    NSMutableArray<NSString*>* sizes = [NSMutableArray arrayWithObjects:@"par$w", @"par$h", nil];
    [decls addObject:decl(@"par$w", cast(u32T, grid[0]))];
    [decls addObject:decl(@"par$h", cast(u32T, grid[1]))];
    // A 3-D grid captures its depth; a 2-D one's is 1, declared in the work
    // item, so a par$d capture means 3-D (the independence check reads that).
    if (hasD)
        {
        [decls addObject:decl(@"par$d", cast(u32T, grid[2]))];
        [sizes addObject:@"par$d"];
        }
    NSMutableArray* names = frame[@"names"];
    NSMutableDictionary* types = frame[@"types"];
    // A size the body only reads under its own name reads the grid's size
    // instead (#776), so par.y * n + par.x is the item it is. As the port.
    parGridSizeAlias(*bodyRef, grid[0], @"par$w", types);
    parGridSizeAlias(*bodyRef, grid[1], @"par$h", types);
    for (NSString* n in sizes)
        {
        if (![names containsObject:n])
            [names addObject:n];
        types[n] = u32T;
        }

    // Each work item: its point, from the flat index.
    NSMutableArray<XTASTNode*>* st = [NSMutableArray array];
    if ([used containsObject:@"par$x"])
        [st addObject:decl(@"par$x", bin(XTBinaryOpMod, ident(@"par$i"), ident(@"par$w")))];
    if ([used containsObject:@"par$y"])
        [st addObject:decl(@"par$y", bin(XTBinaryOpMod, bin(XTBinaryOpDiv, ident(@"par$i"), ident(@"par$w")),
                                         ident(@"par$h")))];
    if (!hasD && [used containsObject:@"par$d"])
        [st addObject:decl(@"par$d", cast(u32T, [[XTLiteralIntNode alloc] initWithValue:1 location:loc]))];
    if ([used containsObject:@"par$z"])
        [st addObject:decl(@"par$z", bin(XTBinaryOpDiv, ident(@"par$i"),
                                         bin(XTBinaryOpMul, ident(@"par$w"), ident(@"par$h"))))];
    [st addObjectsFromArray:(*bodyRef).statements];
    XTBlockNode* item = [[XTBlockNode alloc] initWithStatements:st location:loc];

    // for (u32 par$i in 0..w*h[*d]), counted in i64 at the site.
    XTASTNode* count = bin(XTBinaryOpMul, cast(i64T, ident(@"par$w")), cast(i64T, ident(@"par$h")));
    if (hasD)
        count = bin(XTBinaryOpMul, count, cast(i64T, ident(@"par$d")));
    XTVariableDeclNode* iv = [[XTVariableDeclNode alloc] initWithName:@"par$i" type:u32T
                                                          initialiser:cast(u32T, [[XTLiteralIntNode alloc] initWithValue:0 location:loc])
                                                             location:loc];
    XTForCStyleNode* loop = [[XTForCStyleNode alloc]
        initWithLoopInit:iv
               condition:bin(XTBinaryOpLt, ident(@"par$i"), count)
               increment:[[XTAssignExprNode alloc] initWithOp:XTAssignOpAdd lhs:ident(@"par$i")
                                                         rhs:[[XTLiteralIntNode alloc] initWithValue:1 location:loc]
                                                    location:loc]
                    body:item
                location:loc];
    *bodyRef = [[XTBlockNode alloc] initWithStatements:@[ loop ] location:loc];
    return decls;
    }

/****************************************************************************\
|* A `par` loop with a stride, `for (T i in a..b step s)` (s a literal above
|* 1, ascending): the work items are its iterations, counted from 0, so the
|* loop becomes one over par$k in 0..par$n with `T i = par$a + par$k * s` at
|* the top of each. The start, the end and the count are evaluated once,
|* before the block, into locals (par$a and par$n captured): returned for the
|* site to declare first, as the grid's sizes are. Any other loop is left
|* alone (and gets no declarations). Mirrored in the port (parStepLoop).
\****************************************************************************/
- (NSArray<XTASTNode*>*)parStepLoopFor:(XTBlockNode* _Nonnull* _Nonnull)bodyRef
                                 frame:(NSDictionary*)frame
                                    at:(XTSourceLocation*)loc
    {
    XTBlockNode* body = *bodyRef;
    XTForCStyleNode* loop = body.statements.count == 1 && [body.statements[0] isKindOfClass:[XTForCStyleNode class]]
                                ? (XTForCStyleNode*)body.statements[0] : nil;
    XTVariableDeclNode* iv = [loop.loopInit isKindOfClass:[XTVariableDeclNode class]]
                                 ? (XTVariableDeclNode*)loop.loopInit : nil;
    XTBinaryExprNode* cond = [loop.condition isKindOfClass:[XTBinaryExprNode class]]
                                 ? (XTBinaryExprNode*)loop.condition : nil;
    XTAssignExprNode* inc = [loop.increment isKindOfClass:[XTAssignExprNode class]]
                                ? (XTAssignExprNode*)loop.increment : nil;
    if (!iv || !iv.initialiser || !iv.declaredType || !cond || !inc || !loop.body)
        return @[];
    if (cond.op != XTBinaryOpLt && cond.op != XTBinaryOpLe)
        return @[];
    if (![cond.left isKindOfClass:[XTIdentifierNode class]] ||
        ![((XTIdentifierNode*)cond.left).identName isEqualToString:iv.varName])
        return @[];
    if (inc.assignOp != XTAssignOpAdd || ![inc.lhs isKindOfClass:[XTIdentifierNode class]] ||
        ![((XTIdentifierNode*)inc.lhs).identName isEqualToString:iv.varName] ||
        ![inc.rhs isKindOfClass:[XTLiteralIntNode class]] || ((XTLiteralIntNode*)inc.rhs).intValue < 2)
        return @[];
    int64_t st = ((XTLiteralIntNode*)inc.rhs).intValue;
    XTType* T = iv.declaredType;
    XTASTNode* (^ident)(NSString*) = ^XTASTNode*(NSString* n) {
      return [[XTIdentifierNode alloc] initWithName:n location:loc];
    };
    XTASTNode* (^lit)(int64_t) = ^XTASTNode*(int64_t v) {
      return [[XTLiteralIntNode alloc] initWithValue:v location:loc];
    };
    XTASTNode* (^cast)(XTASTNode*) = ^XTASTNode*(XTASTNode* e) {
      return [[XTCastExprNode alloc] initWithType:T operand:e location:loc];
    };
    XTASTNode* (^bin)(XTBinaryOp, XTASTNode*, XTASTNode*) = ^XTASTNode*(XTBinaryOp op, XTASTNode* l, XTASTNode* r) {
      return [[XTBinaryExprNode alloc] initWithOp:op left:l right:r location:loc];
    };
    XTASTNode* (^decl)(NSString*, XTASTNode*) = ^XTASTNode*(NSString* n, XTASTNode* e) {
      return [[XTVariableDeclNode alloc] initWithName:n type:T initialiser:e location:loc];
    };
    // par$n: none when the range is empty, else ceil((b - a) / s) for `<`
    // and (b - a) / s + 1 for `<=`.
    BOOL incl = cond.op == XTBinaryOpLe;
    XTASTNode* span = bin(XTBinaryOpSub, ident(@"par$b"), ident(@"par$a"));
    XTASTNode* count = incl ? bin(XTBinaryOpAdd, bin(XTBinaryOpDiv, span, lit(st)), lit(1))
                            : bin(XTBinaryOpDiv, bin(XTBinaryOpAdd, span, lit(st - 1)), lit(st));
    XTASTNode* some = bin(incl ? XTBinaryOpGe : XTBinaryOpGt, ident(@"par$b"), ident(@"par$a"));
    NSArray<XTASTNode*>* decls = @[
        decl(@"par$a", cast(iv.initialiser)),
        decl(@"par$b", cast(cond.right)),
        decl(@"par$n", [[XTTernaryExprNode alloc] initWithCondition:some thenExpr:count elseExpr:cast(lit(0)) location:loc]),
    ];
    NSMutableArray* names = frame[@"names"];
    NSMutableDictionary* types = frame[@"types"];
    for (NSString* n in @[ @"par$a", @"par$n" ])
        {
        if (![names containsObject:n])
            [names addObject:n];
        types[n] = T;
        }
    NSMutableArray<XTASTNode*>* item = [NSMutableArray array];
    [item addObject:decl(iv.varName, bin(XTBinaryOpAdd, ident(@"par$a"), bin(XTBinaryOpMul, ident(@"par$k"), lit(st))))];
    if ([loop.body isKindOfClass:[XTBlockNode class]])
        [item addObjectsFromArray:((XTBlockNode*)loop.body).statements];
    else
        [item addObject:loop.body];
    XTForCStyleNode* k = [[XTForCStyleNode alloc]
        initWithLoopInit:decl(@"par$k", cast(lit(0)))
               condition:bin(XTBinaryOpLt, ident(@"par$k"), ident(@"par$n"))
               increment:[[XTAssignExprNode alloc] initWithOp:XTAssignOpAdd lhs:ident(@"par$k") rhs:lit(1) location:loc]
                    body:[[XTBlockNode alloc] initWithStatements:item location:loc]
                location:loc];
    *bodyRef = [[XTBlockNode alloc] initWithStatements:@[ k ] location:loc];
    return decls;
    }

/****************************************************************************\
|* `par [name] (:reduce(op var))* { for (T i in a..b) { … } }` → a ParChunk
|* subclass and its run, the way a block literal becomes a class
|* (private: docs/Design/par-phase1-plan.md, P3). The class's ivars are the
|* captures (a fixed array as a pointer to its first element: `a[i]` reads the
|* same through it) and the reduction variables; run() is the loop over
|* [lo, hi); copyChunk() and merge() serve Par.run (support/generic/lib/Par.xc).
|* The site becomes: make the chunk, Par.run it, fold the reductions back.
\****************************************************************************/
// Whether a grid block's body may be a matrix product, one element a work
// item: it holds a loop whose body is the one statement `s = s + x * y`
// (either operand of the `+` a product) or `s += x * y`. Only a cheap look:
// the par check decides from the lowered block (XTParMatMulWords); this says
// whether the unit needs the runtime's tiled kernel compiled in at all, so a
// par program without one does not pay for it. As the port's parMayBeMatMul.
static BOOL XTParMayBeMatMul(XTBlockNode* body)
    {
    for (XTASTNode* s in body.statements)
        {
        XTASTNode* lb = nil;
        if ([s isKindOfClass:[XTForCStyleNode class]])
            lb = ((XTForCStyleNode*)s).body;
        else if ([s isKindOfClass:[XTForInNode class]])
            lb = ((XTForInNode*)s).body;
        if (!lb)
            continue;
        if ([lb isKindOfClass:[XTBlockNode class]])
            {
            NSArray<XTASTNode*>* st = ((XTBlockNode*)lb).statements;
            if (st.count != 1)
                continue;
            lb = st[0];
            }
        if (![lb isKindOfClass:[XTExpressionStatementNode class]])
            continue;
        XTASTNode* e = ((XTExpressionStatementNode*)lb).expression;
        if (![e isKindOfClass:[XTAssignExprNode class]])
            continue;
        XTAssignExprNode* a = (XTAssignExprNode*)e;
        if (![a.lhs isKindOfClass:[XTIdentifierNode class]] || ![a.rhs isKindOfClass:[XTBinaryExprNode class]])
            continue;
        XTBinaryExprNode* r = (XTBinaryExprNode*)a.rhs;
        BOOL (^isMul)(XTASTNode*) = ^BOOL(XTASTNode* x) {
            return [x isKindOfClass:[XTBinaryExprNode class]] && ((XTBinaryExprNode*)x).op == XTBinaryOpMul;
        };
        if (a.assignOp == XTAssignOpAssign && r.op == XTBinaryOpAdd && (isMul(r.left) || isMul(r.right)))
            return YES;
        if (a.assignOp == XTAssignOpAdd && r.op == XTBinaryOpMul)
            return YES;
        }
    return NO;
    }


- (nullable XTASTNode*)parDesugarBody:(XTBlockNode*)body
                                 frame:(NSDictionary*)frame
                                  name:(nullable NSString*)parName
                            reductions:(NSArray<NSArray<NSString*>*>*)reductions
                                    at:(XTSourceLocation*)loc
    {
    if (frame[@"grid"] && body && XTParMayBeMatMul(body))
        self.parMatMulSeen = YES;
    NSString* label = parName ? [NSString stringWithFormat:@"par %@", parName] : @"par";
    NSArray<XTASTNode*>* gridDecls = [self parGridLoopFor:&body frame:frame at:loc];
    if (gridDecls.count == 0)
        gridDecls = [self parStepLoopFor:&body frame:frame at:loc];
    // ── the loop form: exactly one ascending `for (T i in a..b)` ──
    XTForCStyleNode* loop = body.statements.count == 1 && [body.statements[0] isKindOfClass:[XTForCStyleNode class]]
                                ? (XTForCStyleNode*)body.statements[0] : nil;
    // A `break` leaving the loop would end only the work item, or the chunk
    // of items a thread runs, as the range is cut: not the loop. Refused, as
    // a par :grid body refuses one (#2209); `continue` ends a work item.
    XTASTNode* brk = loop && !frame[@"grid"] ? XTParItemBreak(loop.body) : nil;
    if (brk)
        [self.diagnostics emitError:@"'break' would leave the 'par' block's loop, whose work items run in parallel; "
                                     "'continue' ends a work item"
                                 at:brk.location];
    XTVariableDeclNode* iv = [loop.loopInit isKindOfClass:[XTVariableDeclNode class]]
                                 ? (XTVariableDeclNode*)loop.loopInit : nil;
    XTBinaryExprNode* cond = [loop.condition isKindOfClass:[XTBinaryExprNode class]]
                                 ? (XTBinaryExprNode*)loop.condition : nil;
    // The step: `i += 1` (what a range loop desugars to), and from 0.8.1 the
    // C-style spellings too — `i++`, `++i`, `i = i + 1` — so --par-style=auto can
    // take a C-style loop as it takes a range loop.
    BOOL stepOk = NO;
    XTASTNode* inc = loop.increment;
    BOOL (^isIv)(XTASTNode*) = ^BOOL(XTASTNode* e) {
        return [e isKindOfClass:[XTIdentifierNode class]] && [((XTIdentifierNode*)e).identName isEqualToString:iv.varName];
    };
    if ([inc isKindOfClass:[XTAssignExprNode class]])
        {
        XTAssignExprNode* a = (XTAssignExprNode*)inc;
        BOOL one = parStepIsOne(a.rhs);
        if (a.assignOp == XTAssignOpAdd && one)
            stepOk = YES;
        else if (a.assignOp == XTAssignOpAssign && isIv(a.lhs) && [a.rhs isKindOfClass:[XTBinaryExprNode class]])
            {
            XTBinaryExprNode* b = (XTBinaryExprNode*)a.rhs;
            stepOk = b.op == XTBinaryOpAdd && isIv(b.left) && parStepIsOne(b.right);
            }
        }
    else if ([inc isKindOfClass:[XTPostfixExprNode class]])
        stepOk = ((XTPostfixExprNode*)inc).postfixOp == XTPostfixOpInc && isIv(((XTPostfixExprNode*)inc).operand);
    else if ([inc isKindOfClass:[XTUnaryExprNode class]])
        stepOk = ((XTUnaryExprNode*)inc).op == XTUnaryOpPreInc && isIv(((XTUnaryExprNode*)inc).operand);
    BOOL ok = loop && iv && iv.initialiser && iv.declaredType && cond
              && (cond.op == XTBinaryOpLt || cond.op == XTBinaryOpLe)
              && isIv(cond.left) && stepOk;
    if (!ok)
        {
        [self.diagnostics emitError:[NSString stringWithFormat:@"a '%@' block's body is one ascending loop: "
                                                                 "par { for (T i in a..b) { ... } }",
                                                               label]
                                 at:loc];
        return nil;
        }
    if (![self parRuntimeInScope])
        {
        [self.diagnostics emitError:@"a 'par' block needs its runtime: #import \"Par.xc\"" at:loc];
        return nil;
        }
    XTType* ivT = iv.declaredType;

    // ── captures, reductions, writes ──
    NSArray<NSString*>* frameNames = frame[@"names"];
    NSDictionary* frameTypes = frame[@"types"];
    NSSet* written = frame[@"written"];
    NSMutableDictionary<NSString*, NSArray<NSString*>*>* redByVar = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString*, XTType*>* redTypes = [NSMutableDictionary dictionary];
    for (NSArray<NSString*>* r in reductions)
        {
        NSUInteger d = 0;
        NSDictionary* info = [self blkLookup:r[1] depth:&d];
        XTType* t = frameTypes[r[1]] ?: (info ? info[@"type"] : nil);
        BOOL isArr = r.count > 2;
        // An array reduction's array may be a global as well.
        if (![t isKindOfClass:[XTType class]] && isArr)
            t = self.blkState[@"topVars"][r[1]];
        if (![t isKindOfClass:[XTType class]])
            {
            if (isArr)
                [self.diagnostics emitError:[NSString stringWithFormat:@"':reduce(%@ %@[])': '%@' is not an array "
                                                                         "declared before the '%@' block",
                                                                       r[0], r[1], r[1], label]
                                         at:loc];
            else
                [self.diagnostics emitError:[NSString stringWithFormat:@"':reduce(%@ %@)': '%@' is not a local "
                                                                         "declared before the '%@' block",
                                                                       r[0], r[1], r[1], label]
                                         at:loc];
            return nil;
            }
        // `:reduce(+ h[])`: + | & or ^ over an array of integers of a size
        // known when the program is built, which the body only updates, as
        // h[k] op= x or h[k] = h[k] op x (the frame walk counted those).
        if (isArr)
            {
            NSString* op = r[0];
            if (![op isEqualToString:@"+"] && ![op isEqualToString:@"|"] && ![op isEqualToString:@"&"]
                && ![op isEqualToString:@"^"] && ![op isEqualToString:@"min"] && ![op isEqualToString:@"max"])
                {
                [self.diagnostics emitError:[NSString stringWithFormat:@"':reduce(%@ %@[])': an array reduction "
                                                                         "takes + | & ^ min or max",
                                                                       op, r[1]]
                                         at:loc];
                return nil;
                }
            if (!parArrCode(t, op))
                {
                [self.diagnostics emitError:[NSString stringWithFormat:@"':reduce(%@ %@[])': '%@' is not an array of "
                                                                         "integers (u8 to u64, i8 to i64) of a size "
                                                                         "known when the program is built",
                                                                       op, r[1], r[1]]
                                         at:loc];
                return nil;
                }
            NSNumber* nr = frame[@"refs"][r[1]];
            NSNumber* nu = frame[@"updates"][[op stringByAppendingString:r[1]]];
            BOOL mm = [op isEqualToString:@"min"] || [op isEqualToString:@"max"];
            if (mm && (!nr || !nu || nr.unsignedIntValue != nu.unsignedIntValue))
                {
                [self.diagnostics emitError:[NSString stringWithFormat:@"':reduce(%@ %@[])': the '%@' block uses '%@' "
                                                                         "other than as if (x %@ %@[k]) %@[k] = x",
                                                                       op, r[1], label, r[1],
                                                                       [op isEqualToString:@"min"] ? @"<" : @">", r[1], r[1]]
                                         at:loc];
                return nil;
                }
            if (!nr || !nu || nr.unsignedIntValue != nu.unsignedIntValue)
                {
                [self.diagnostics emitError:[NSString stringWithFormat:@"':reduce(%@ %@[])': the '%@' block uses '%@' "
                                                                         "other than as %@[k] %@= x or %@[k] = %@[k] %@ x",
                                                                       op, r[1], label, r[1], r[1], op, r[1], r[1], op]
                                         at:loc];
                return nil;
                }
            }
        redByVar[r[1]] = r;
        redTypes[r[1]] = t;
        }
    NSMutableArray<NSString*>* caps = [NSMutableArray array];
    for (NSString* cn in frameNames)
        if (!redByVar[cn])
            [caps addObject:cn];
    for (NSString* cn in caps)
        {
        XTType* t = frameTypes[cn];
        if ([written containsObject:cn] && ![t isKindOfClass:[XTArrayType class]])
            {
            [self.diagnostics emitError:[NSString stringWithFormat:@"a '%@' block cannot assign to '%@': every work "
                                                                     "item has its own copy of it. Make it a reduction "
                                                                     "(:reduce(+ %@)) or write into an array",
                                                                   label, cn, cn]
                                     at:loc];
            return nil;
            }
        }
    // A capture becomes an ivar of the block's class, whose own methods and
    // range fields are named below. A capture with one of those names keeps
    // its name in the body, a local of run() spelled as the source spells it,
    // and its ivar is `__par_<name>` (fieldOf): `lo` as a capture made the
    // loop start from the capture, and `run` made the body's run resolve to
    // the block's ("calls itself recursively"). The local is what makes the
    // body's name mean the capture, so a capture with no local (a struct) is
    // still refused by those names, as is any name beginning `__par_`, the
    // block's own.
    static NSSet<NSString*>* reservedCapture = nil;
    if (!reservedCapture)
        reservedCapture = [NSSet setWithArray:@[ @"run", @"go", @"lo", @"hi", @"merge", @"copyChunk", @"parName", @"defaultDevice", @"runsOnce",
                                                 @"gpuSource", @"gpuLength", @"gpuGlobal", @"gpuGlobalBytes",
                                                 @"gpuReadsOnly", @"gpuReadsOnlyGlobal", @"gpuWritesAll",
                                                 @"gpuWritesAllOwn" ]];
    BOOL (^hasLocal)(XTType*) = ^BOOL(XTType* t) {
        if ([t isKindOfClass:[XTArrayType class]])
            return YES;
        return (t.kind == XTTypeKindPointer || t.isInteger || t.isFloating || t.kind == XTTypeKindBool) &&
               t.kind != XTTypeKindEnum;
    };
    NSString* (^fieldOf)(NSString*) = ^NSString*(NSString* n) {
        return [reservedCapture containsObject:n] ? [@"__par_" stringByAppendingString:n] : n;
    };
    for (NSString* cn in frameNames)
        if ([cn hasPrefix:@"__par_"] || ([reservedCapture containsObject:cn] && !redByVar[cn] && !hasLocal(frameTypes[cn])))
            {
            [self.diagnostics emitError:[NSString stringWithFormat:@"a '%@' block cannot capture '%@': the name is one "
                                                                     "of the block's own (%@). Rename "
                                                                     "the variable",
                                                                   label, cn, [cn hasPrefix:@"__par_"] ? @"names beginning __par_"
                                                                     : @"run, go, lo, hi, merge, copyChunk, parName, defaultDevice, runsOnce, gpuSource, gpuLength, gpuGlobal, gpuGlobalBytes, gpuReadsOnly, gpuReadsOnlyGlobal, gpuWritesAll, for a struct"]
                                     at:loc];
            return nil;
            }
    // A global the body names is reached by that name from the block's run(),
    // where the block's range fields lo and hi, and its __par_ names, are
    // found first: `lo[i]` in the body indexed the range start. As the port.
    for (NSString* gn in frame[@"outer"])
        if (self.blkState[@"topVars"][gn] && !redByVar[gn] &&
            ([gn isEqualToString:@"lo"] || [gn isEqualToString:@"hi"] || [gn hasPrefix:@"__par_"]))
            {
            [self.diagnostics emitError:[NSString stringWithFormat:@"a '%@' block cannot capture '%@': the name is one "
                                                                     "of the block's own (%@). Rename "
                                                                     "the variable",
                                                                   label, gn, [gn hasPrefix:@"__par_"] ? @"names beginning __par_"
                                                                     : @"lo, hi, for a global"]
                                     at:loc];
            return nil;
            }

    // ── the class ──
    NSUInteger counter = [self.blkState[@"parCounter"] unsignedIntegerValue];
    self.blkState[@"parCounter"] = @(counter + 1);
    NSString* implName = [self generatedName:@"ParImpl$" at:loc par:YES];
    XTType* implMarker = [[XTType alloc] initWithKind:XTTypeKindClass displayName:implName];
    [self.typeTable registerType:implMarker forName:implName];
    XTType* implPtr = [XTPointerType pointerToType:implMarker];
    XTType* chunkPtr = [XTPointerType pointerToType:[self.typeTable typeForName:@"ParChunk"]];
    XTType* i64T = [self.typeTable typeForName:@"i64"];

    XTASTNode* (^ident)(NSString*) = ^XTASTNode*(NSString* n) {
      return [[XTIdentifierNode alloc] initWithName:n location:loc];
    };
    XTASTNode* (^member)(NSString*, NSString*) = ^XTASTNode*(NSString* b, NSString* m) {
      return [[XTMemberAccessNode alloc] initWithBase:ident(b) memberName:m isArrow:NO location:loc];
    };
    // The ivar, from a method of the block: by its plain name as before, and
    // as self.__par_<name> when it was renamed.
    XTASTNode* (^fieldRef)(NSString*) = ^XTASTNode*(NSString* n) {
        return [reservedCapture containsObject:n] ? member(@"self", fieldOf(n)) : ident(n);
    };
    // The chunk's own range: self.lo when a capture's local is called lo.
    XTASTNode* (^rangeRef)(NSString*) = ^XTASTNode*(NSString* n) {
        return [frameNames containsObject:n] ? member(@"self", n) : ident(n);
    };
    XTASTNode* (^stmt)(XTASTNode*) = ^XTASTNode*(XTASTNode* e) {
      return [[XTExpressionStatementNode alloc] initWithExpression:e location:loc];
    };
    XTASTNode* (^assign)(XTASTNode*, XTASTNode*) = ^XTASTNode*(XTASTNode* l, XTASTNode* r) {
      return stmt([[XTAssignExprNode alloc] initWithOp:XTAssignOpAssign lhs:l rhs:r location:loc]);
    };
    XTASTNode* (^cast)(XTType*, XTASTNode*) = ^XTASTNode*(XTType* t, XTASTNode* e) {
      return [[XTCastExprNode alloc] initWithType:t operand:e location:loc];
    };
    // A reduction's starting value: the identity for + * ^, and for the
    // idempotent & | min max the variable's current value (min(x, x) == x).
    XTASTNode* (^startOf)(NSArray<NSString*>*, XTASTNode*) = ^XTASTNode*(NSArray<NSString*>* r, XTASTNode* cur) {
      NSString* op = r[0];
      XTType* t = redTypes[r[1]];
      // Under accuracy a float sum starts from -0.0, the identity that keeps
      // every value as it is (+0.0 turns a -0.0 into +0.0): what the fixed
      // order (#2118) pads with, on the CPU and on a GPU alike.
      XTType* sf32 = [self.typeTable typeForName:@"f32"];
      if ([op isEqualToString:@"+"] && !frame[@"fast"] && (t == sf32 || t == [self.typeTable typeForName:@"f64"]))
          return [[XTMethodCallExprNode alloc] initWithReceiver:ident(@"Par")
                                                     methodName:t == sf32 ? @"negZeroF32" : @"negZeroF64"
                                                      arguments:@[] location:loc];
      if ([op isEqualToString:@"+"] || [op isEqualToString:@"^"])
          return cast(t, [[XTLiteralIntNode alloc] initWithValue:0 location:loc]);
      if ([op isEqualToString:@"*"])
          return cast(t, [[XTLiteralIntNode alloc] initWithValue:1 location:loc]);
      return cur;
    };
    // `dst = dst OP src` for + * & | ^; for min / max `if (src < dst) dst = src`.
    XTASTNode* (^fold)(NSString*, XTASTNode*, XTASTNode*, XTASTNode*) =
        ^XTASTNode*(NSString* op, XTASTNode* dst, XTASTNode* dst2, XTASTNode* src) {
          if ([op isEqualToString:@"min"] || [op isEqualToString:@"max"])
              {
              XTASTNode* c = [[XTBinaryExprNode alloc] initWithOp:([op isEqualToString:@"min"] ? XTBinaryOpLt : XTBinaryOpGt)
                                                             left:src
                                                            right:dst2
                                                         location:loc];
              XTBlockNode* then = [[XTBlockNode alloc] initWithStatements:@[ assign(dst, src) ] location:loc];
              return [[XTIfNode alloc] initWithCondition:c thenBlock:then elseBlock:nil location:loc];
              }
          XTBinaryOp bop = [op isEqualToString:@"+"] ? XTBinaryOpAdd
                           : [op isEqualToString:@"*"] ? XTBinaryOpMul
                           : [op isEqualToString:@"&"] ? XTBinaryOpBitAnd
                           : [op isEqualToString:@"|"] ? XTBinaryOpBitOr
                                                       : XTBinaryOpBitXor;
          return assign(dst, [[XTBinaryExprNode alloc] initWithOp:bop left:dst2 right:src location:loc]);
        };

    NSMutableArray<XTVariableDeclNode*>* ivars = [NSMutableArray array];
    for (NSString* cn in caps)
        {
        XTType* t = frameTypes[cn];
        if ([t isKindOfClass:[XTArrayType class]])
            t = [XTPointerType pointerToType:((XTArrayType*)t).elementType];
        [ivars addObject:[[XTVariableDeclNode alloc] initWithName:fieldOf(cn) type:t initialiser:nil location:loc]];
        }
    // An array reduction's ivar points at the array the chunk updates: the
    // real one in the block's own chunk, a private copy in every other.
    XTType* (^redIvarType)(NSArray<NSString*>*) = ^XTType*(NSArray<NSString*>* r) {
        if (r.count > 2)
            return [XTPointerType pointerToType:((XTArrayType*)redTypes[r[1]]).elementType];
        return redTypes[r[1]];
    };
    for (NSArray<NSString*>* r in reductions)
        [ivars addObject:[[XTVariableDeclNode alloc] initWithName:fieldOf(r[1]) type:redIvarType(r) initialiser:nil location:loc]];
    // Each captured tensor's GPU form, after everything else: its storage's
    // elements (`__par_<t>_d`, a buffer of the whole storage, so every view
    // of one storage is one buffer), the storage's bytes (`_n`), and the
    // view's offset (`_o`) and strides (`_s<k>`), all set at the site. The
    // CPU's run() reads the tensor itself; the kernel module reads these in
    // place of the tensor's header (XTIRParCheck's tensor fields). Mirrored
    // in the port.
    XTType* u64T = [self.typeTable typeForName:@"u64"];
    NSMutableArray<NSString*>* tensorCaps = [NSMutableArray array];
    for (NSString* cn in caps)
        {
        NSInteger R = parTensorRank(frameTypes[cn]);
        XTType* et = R ? parTensorElement(frameTypes[cn], self.typeTable) : nil;
        if (!et)
            continue;
        [tensorCaps addObject:cn];
        NSString* h = [@"__par_" stringByAppendingString:fieldOf(cn)];
        [ivars addObject:[[XTVariableDeclNode alloc] initWithName:[h stringByAppendingString:@"_d"]
                                                            type:[XTPointerType pointerToType:et]
                                                     initialiser:nil
                                                        location:loc]];
        [ivars addObject:[[XTVariableDeclNode alloc] initWithName:[h stringByAppendingString:@"_n"] type:i64T initialiser:nil location:loc]];
        [ivars addObject:[[XTVariableDeclNode alloc] initWithName:[h stringByAppendingString:@"_o"] type:u64T initialiser:nil location:loc]];
        for (NSInteger k = 0; k < R; k++)
            [ivars addObject:[[XTVariableDeclNode alloc] initWithName:[NSString stringWithFormat:@"%@_s%ld", h, (long)k]
                                                                type:u64T
                                                         initialiser:nil
                                                            location:loc]];
        }
    // The hidden fields of tensor cn, by suffix.
    NSArray<NSString*>* (^tensorHidden)(NSString*) = ^NSArray<NSString*>*(NSString* cn) {
        NSString* h = [@"__par_" stringByAppendingString:fieldOf(cn)];
        NSMutableArray<NSString*>* out = [NSMutableArray arrayWithObjects:[h stringByAppendingString:@"_d"],
                                                                          [h stringByAppendingString:@"_n"],
                                                                          [h stringByAppendingString:@"_o"], nil];
        for (NSInteger k = 0; k < parTensorRank(frameTypes[cn]); k++)
            [out addObject:[NSString stringWithFormat:@"%@_s%ld", h, (long)k]];
        return out;
    };

    NSMutableArray<XTMethodDeclNode*>* methods = [NSMutableArray array];
    // run(): the loop over [lo, hi), the body verbatim.
        {
        XTVariableDeclNode* init = [[XTVariableDeclNode alloc] initWithName:iv.varName
                                                                       type:ivT
                                                                initialiser:cast(ivT, rangeRef(@"lo"))
                                                                   location:loc];
        XTASTNode* c = [[XTBinaryExprNode alloc] initWithOp:XTBinaryOpLt
                                                       left:ident(iv.varName)
                                                      right:cast(ivT, ident(@"__par_hi"))
                                                   location:loc];
        XTForCStyleNode* f = [[XTForCStyleNode alloc] initWithLoopInit:init
                                                             condition:c
                                                             increment:loop.increment
                                                                  body:loop.body
                                                              location:loc];
        // The block's goal holds for the CPU path too: under speed (the
        // default), a matrix multiply in the body may skip its NaN check.
        f.goal = frame[@"fast"] ? 1 : 2;
        // Each reduction accumulates in a LOCAL of run(), seeded from the
        // ivar and stored back after the loop. The ivar is object memory, so a
        // Load/Add/Store each iteration is not a phi and the vectoriser
        // declines (the CPU loop stayed scalar); a local is promoted to a phi
        // and vectorises. The write-back keeps the ivar, which merge() folds
        // and the GPU printers read as the per-thread partial.
        //
        // The loop's UPPER BOUND is hoisted into a local too. `i < self.hi`
        // reads the ivar in the loop HEADER every iteration, so the header
        // carries a memory op: the vectoriser requires a pure header (the
        // bound is what its guard tests), so every par loop was refused and
        // stayed scalar while the same loop written by hand — and OpenMP —
        // vectorised. Reading `hi` once, before the loop, makes the header the
        // guard alone. `lo` was already evaluated once, in the for-init.
        NSMutableArray<XTASTNode*>* stmts = [NSMutableArray array];
        [stmts addObject:[[XTVariableDeclNode alloc] initWithName:@"__par_hi" type:ivT
                                                    initialiser:cast(ivT, rangeRef(@"hi")) location:loc]];
        // Every CAPTURE is read into a local of run() once, too. The body
        // names a capture as the ivar, so each use was a load from the block
        // object inside the loop, and with a store in the loop (an element
        // written) the hoister cannot move any load: the CPU path reloaded
        // every captured pointer for every element and ran a third slower
        // than the same loop over globals. A capture never changes inside the
        // body (a scalar is refused above, an array's elements are written
        // through the pointer), so the local is the ivar's value throughout,
        // and shadows it: the body is unchanged. The GPU printers read the
        // load from the entry block as they read it from the body (a Load
        // of `FieldAddr self, k` is buffer k wherever it is). Pointers and
        // scalars only: a struct local is an aggregate copy, which the GPU
        // printers cannot express, and the body reads its fields through
        // the ivar as before.
        for (NSString* cn in caps)
            {
            XTType* t = frameTypes[cn];
            if ([t isKindOfClass:[XTArrayType class]])
                t = [XTPointerType pointerToType:((XTArrayType*)t).elementType];
            if ((t.kind != XTTypeKindPointer && !t.isInteger && !t.isFloating && t.kind != XTTypeKindBool) ||
                t.kind == XTTypeKindEnum)
                continue; // an enum counts as an integer here; the port knows it by name only
            [stmts addObject:[[XTVariableDeclNode alloc] initWithName:cn type:t
                                                       initialiser:member(@"self", fieldOf(cn)) location:loc]];
            }
        // An array reduction's local is the pointer the body indexes (it
        // shadows a global of that name); nothing is stored back.
        for (NSArray<NSString*>* r in reductions)
            [stmts addObject:[[XTVariableDeclNode alloc] initWithName:r[1] type:redIvarType(r)
                                                       initialiser:member(@"self", fieldOf(r[1])) location:loc]];
        [stmts addObject:f];
        for (NSArray<NSString*>* r in reductions)
            if (r.count <= 2)
                [stmts addObject:assign(member(@"self", fieldOf(r[1])), ident(r[1]))];
        XTBlockNode* rb = [[XTBlockNode alloc] initWithStatements:stmts location:loc];
        [methods addObject:[[XTMethodDeclNode alloc] initWithName:@"run" returnTypes:@[ [XTType voidType] ]
                                                       parameters:@[] isStatic:NO isVarArgs:NO body:rb location:loc]];
        }
    // ── A float reduction's fixed order under :goal(accuracy) (#2118) ──
    // A + or * over f32 or f64 in a one-dimensional block whose goal is
    // accuracy: runTree() computes the items as 256-item chunks, aligned to
    // the range's start. Each item's own updates make its value (from the
    // operation's identity); a chunk's values are combined by the fixed tree
    // (Par.chunkTree...) into its slot of the parts array the site gave; the
    // site combines the chunks by the same tree when every piece took it
    // (__par_treed). The running value is kept too, so a piece cut elsewhere
    // (a tile's) runs run() and the site folds the running values as before.
    XTType* f32T = [self.typeTable typeForName:@"f32"];
    XTType* f64T = [self.typeTable typeForName:@"f64"];
    NSMutableArray<NSArray<NSString*>*>* treeRed = [NSMutableArray array];
    if (!frame[@"fast"] && !frame[@"grid"] && gridDecls.count == 0)
        for (NSArray<NSString*>* r in reductions)
            if (r.count == 2 && ([r[0] isEqualToString:@"+"] || [r[0] isEqualToString:@"*"]) &&
                (redTypes[r[1]] == f32T || redTypes[r[1]] == f64T))
                [treeRed addObject:r];
    NSString* (^treeFn)(NSString*, NSArray<NSString*>*) = ^NSString*(NSString* level, NSArray<NSString*>* r) {
        return [NSString stringWithFormat:@"%@%@%@", level, [r[0] isEqualToString:@"+"] ? @"Add" : @"Mul",
                                          redTypes[r[1]] == f32T ? @"F32" : @"F64"];
    };
    XTType* boolT = [self.typeTable typeForName:@"bool"];
    if (treeRed.count)
        {
        // The parts' address as an integer: a pointer field would be one of
        // the block's arrays to the runtime (its overlap guard, the GPU's
        // buffers), which the parts are not.
        for (NSArray<NSString*>* r in treeRed)
            [ivars addObject:[[XTVariableDeclNode alloc] initWithName:[@"__par_tp_" stringByAppendingString:r[1]]
                                                                type:[self.typeTable typeForName:@"u64"]
                                                         initialiser:nil
                                                            location:loc]];
        [ivars addObject:[[XTVariableDeclNode alloc] initWithName:@"__par_tbase" type:i64T initialiser:nil location:loc]];
        [ivars addObject:[[XTVariableDeclNode alloc] initWithName:@"__par_tend" type:i64T initialiser:nil location:loc]];
        [ivars addObject:[[XTVariableDeclNode alloc] initWithName:@"__par_treed" type:boolT initialiser:nil location:loc]];
        XTASTNode* (^lit)(int64_t) = ^XTASTNode*(int64_t v) {
          return [[XTLiteralIntNode alloc] initWithValue:v location:loc];
        };
        XTASTNode* (^bin)(XTBinaryOp, XTASTNode*, XTASTNode*) = ^XTASTNode*(XTBinaryOp op, XTASTNode* l, XTASTNode* r) {
          return [[XTBinaryExprNode alloc] initWithOp:op left:l right:r location:loc];
        };
        // treeOrder(): this block has one.
        [methods addObject:[[XTMethodDeclNode alloc]
                               initWithName:@"treeOrder" returnTypes:@[ boolT ] parameters:@[] isStatic:NO isVarArgs:NO
                                       body:[[XTBlockNode alloc] initWithStatements:@[ [[XTReturnNode alloc]
                                                                                        initWithValues:@[ [[XTLiteralBoolNode alloc] initWithBool:YES location:loc] ]
                                                                                              location:loc] ]
                                                                           location:loc]
                                   location:loc]];
        // runTree()
        NSMutableArray<XTASTNode*>* st = [NSMutableArray array];
        // A piece not on chunk boundaries (a tile's) runs as run() does.
        XTASTNode* rel = bin(XTBinaryOpSub, rangeRef(@"lo"), member(@"self", @"__par_tbase"));
        XTASTNode* relHi = bin(XTBinaryOpSub, rangeRef(@"hi"), member(@"self", @"__par_tbase"));
        XTASTNode* offLo = bin(XTBinaryOpNeq, bin(XTBinaryOpMod, rel, lit(256)), lit(0));
        XTASTNode* offHi = bin(XTBinaryOpLogAnd, bin(XTBinaryOpNeq, rangeRef(@"hi"), member(@"self", @"__par_tend")),
                               bin(XTBinaryOpNeq, bin(XTBinaryOpMod, relHi, lit(256)), lit(0)));
        // Through a ParChunk*, as Par.run calls it: called on this class,
        // run() would count as a method called on the heap and retain self,
        // which no GPU kernel may.
        XTASTNode* plain = [[XTMethodCallExprNode alloc] initWithReceiver:cast(chunkPtr, ident(@"self")) methodName:@"run" arguments:@[]
                                                                 location:loc];
        [st addObject:[[XTIfNode alloc] initWithCondition:bin(XTBinaryOpLogOr, offLo, offHi)
                                                thenBlock:[[XTBlockNode alloc] initWithStatements:@[ stmt(plain),
                                                                                                     [[XTReturnNode alloc] initWithValues:@[] location:loc] ]
                                                                                         location:loc]
                                                elseBlock:nil
                                                 location:loc]];
        [st addObject:assign(member(@"self", @"__par_treed"), [[XTLiteralBoolNode alloc] initWithBool:YES location:loc])];
        // The captures and reductions as run() reads them: locals.
        for (NSString* cn in caps)
            {
            XTType* t = frameTypes[cn];
            if ([t isKindOfClass:[XTArrayType class]])
                t = [XTPointerType pointerToType:((XTArrayType*)t).elementType];
            if ((t.kind != XTTypeKindPointer && !t.isInteger && !t.isFloating && t.kind != XTTypeKindBool) ||
                t.kind == XTTypeKindEnum)
                continue;
            [st addObject:[[XTVariableDeclNode alloc] initWithName:cn type:t initialiser:member(@"self", fieldOf(cn)) location:loc]];
            }
        for (NSArray<NSString*>* r in reductions)
            [st addObject:[[XTVariableDeclNode alloc] initWithName:r[1] type:redIvarType(r)
                                                       initialiser:member(@"self", fieldOf(r[1])) location:loc]];
        for (NSArray<NSString*>* r in treeRed)
            {
            XTType* rt = redTypes[r[1]];
            [st addObject:[[XTVariableDeclNode alloc] initWithName:[@"__par_lv_" stringByAppendingString:r[1]]
                                                             type:[XTArrayType arrayOfType:rt count:256]
                                                      initialiser:nil
                                                         location:loc]];
            XTASTNode* idv = [r[0] isEqualToString:@"+"]
                ? [[XTMethodCallExprNode alloc] initWithReceiver:ident(@"Par")
                                                      methodName:rt == f32T ? @"negZeroF32" : @"negZeroF64"
                                                       arguments:@[] location:loc]
                : cast(rt, lit(1));
            [st addObject:[[XTVariableDeclNode alloc] initWithName:[@"__par_id_" stringByAppendingString:r[1]] type:rt
                                                       initialiser:idv location:loc]];
            // The running value, for a run whose pieces did not all take the
            // tree: the chunks' values folded in order (any order serves it).
            [st addObject:[[XTVariableDeclNode alloc] initWithName:[@"__par_run_" stringByAppendingString:r[1]] type:rt
                                                       initialiser:ident(r[1]) location:loc]];
            }
        [st addObject:[[XTVariableDeclNode alloc] initWithName:@"__par_s" type:i64T initialiser:cast(i64T, rangeRef(@"lo")) location:loc]];
        [st addObject:[[XTVariableDeclNode alloc] initWithName:@"__par_e" type:i64T initialiser:nil location:loc]];
        // One chunk: its items, then the tree into its slot. An item's body
        // runs in a pass of its own when a `continue` or `break` in it would
        // end the item; else as it is, which the optimiser keeps straight.
        NSMutableArray<XTASTNode*>* chunk = [NSMutableArray array];
        XTASTNode* end256 = bin(XTBinaryOpAdd, ident(@"__par_s"), lit(256));
        [chunk addObject:assign(ident(@"__par_e"),
                                [[XTTernaryExprNode alloc] initWithCondition:bin(XTBinaryOpLt, end256, cast(i64T, rangeRef(@"hi")))
                                                                    thenExpr:bin(XTBinaryOpAdd, ident(@"__par_s"), lit(256))
                                                                    elseExpr:cast(i64T, rangeRef(@"hi"))
                                                                    location:loc])];
        NSMutableArray<XTASTNode*>* item = [NSMutableArray array];
        for (NSArray<NSString*>* r in treeRed)
            [item addObject:assign(ident(r[1]), ident([@"__par_id_" stringByAppendingString:r[1]]))];
        XTVariableDeclNode* once = [[XTVariableDeclNode alloc] initWithName:@"__par_once" type:[self.typeTable typeForName:@"u8"]
                                                                initialiser:cast([self.typeTable typeForName:@"u8"], lit(0)) location:loc];
        XTASTNode* onceInc = [[XTPostfixExprNode alloc] initWithOp:XTPostfixOpInc operand:ident(@"__par_once") location:loc];
        XTForCStyleNode* pass = [[XTForCStyleNode alloc] initWithLoopInit:once
                                                                condition:bin(XTBinaryOpLt, ident(@"__par_once"), cast([self.typeTable typeForName:@"u8"], lit(1)))
                                                                increment:onceInc
                                                                     body:XTASTDeepCopy(loop.body)
                                                                 location:loc];
        pass.goal = 2;
        if (XTParItemExits(loop.body))
            [item addObject:pass];
        else
            [item addObject:XTASTDeepCopy(loop.body)];
        for (NSArray<NSString*>* r in treeRed)
            {
            XTASTNode* slot = [[XTSubscriptExprNode alloc] initWithBase:ident([@"__par_lv_" stringByAppendingString:r[1]])
                                                                  index:bin(XTBinaryOpSub, cast(i64T, ident(iv.varName)), ident(@"__par_s"))
                                                               location:loc];
            [item addObject:assign(slot, ident(r[1]))];
            }
        XTVariableDeclNode* ii = [[XTVariableDeclNode alloc] initWithName:iv.varName type:ivT
                                                              initialiser:cast(ivT, ident(@"__par_s")) location:loc];
        XTForCStyleNode* items = [[XTForCStyleNode alloc]
            initWithLoopInit:ii
                   condition:bin(XTBinaryOpLt, ident(iv.varName), cast(ivT, ident(@"__par_e")))
                   increment:[[XTPostfixExprNode alloc] initWithOp:XTPostfixOpInc operand:ident(iv.varName) location:loc]
                        body:[[XTBlockNode alloc] initWithStatements:item location:loc]
                    location:loc];
        items.goal = 2;
        [chunk addObject:items];
        for (NSArray<NSString*>* r in treeRed)
            {
            XTASTNode* parts = cast([XTPointerType pointerToType:redTypes[r[1]]],
                                    cast([self.typeTable typeForName:@"pointer"], member(@"self", [@"__par_tp_" stringByAppendingString:r[1]])));
            XTASTNode* at = [[XTSubscriptExprNode alloc] initWithBase:parts
                                                                index:bin(XTBinaryOpDiv, bin(XTBinaryOpSub, ident(@"__par_s"), member(@"self", @"__par_tbase")), lit(256))
                                                             location:loc];
            XTASTNode* lv0 = [[XTUnaryExprNode alloc] initWithOp:XTUnaryOpAddrOf
                                                         operand:[[XTSubscriptExprNode alloc] initWithBase:ident([@"__par_lv_" stringByAppendingString:r[1]])
                                                                                                      index:lit(0) location:loc]
                                                        location:loc];
            XTASTNode* tree = [[XTMethodCallExprNode alloc] initWithReceiver:ident(@"Par") methodName:treeFn(@"chunkTree", r)
                                                                  arguments:@[ lv0, cast([self.typeTable typeForName:@"u32"],
                                                                                         bin(XTBinaryOpSub, ident(@"__par_e"), ident(@"__par_s"))) ]
                                                                   location:loc];
            [chunk addObject:assign(at, tree)];
            XTASTNode* again = [[XTSubscriptExprNode alloc] initWithBase:XTASTDeepCopy(parts)
                                                                   index:bin(XTBinaryOpDiv, bin(XTBinaryOpSub, ident(@"__par_s"), member(@"self", @"__par_tbase")), lit(256))
                                                                location:loc];
            [chunk addObject:fold(r[0], ident([@"__par_run_" stringByAppendingString:r[1]]),
                                  ident([@"__par_run_" stringByAppendingString:r[1]]), again)];
            }
        [chunk addObject:assign(ident(@"__par_s"), ident(@"__par_e"))];
        [st addObject:[[XTWhileNode alloc] initWithCondition:bin(XTBinaryOpLt, ident(@"__par_s"), cast(i64T, rangeRef(@"hi")))
                                                        body:[[XTBlockNode alloc] initWithStatements:chunk location:loc]
                                                    location:loc]];
        for (NSArray<NSString*>* r in treeRed)
            [st addObject:assign(ident(r[1]), ident([@"__par_run_" stringByAppendingString:r[1]]))];
        for (NSArray<NSString*>* r in reductions)
            if (r.count <= 2)
                [st addObject:assign(member(@"self", fieldOf(r[1])), ident(r[1]))];
        [methods addObject:[[XTMethodDeclNode alloc] initWithName:@"runTree" returnTypes:@[ [XTType voidType] ]
                                                       parameters:@[] isStatic:NO isVarArgs:NO
                                                             body:[[XTBlockNode alloc] initWithStatements:st location:loc]
                                                         location:loc]];
        }
    // copyChunk(): a fresh chunk with the same captures, reductions at their start.
        {
        NSMutableArray<XTASTNode*>* st = [NSMutableArray array];
        // `__par_t` (refused as a capture, as __par_hi is): as `t` it shadowed a
        // capture called t (the port's parser says the same).
        [st addObject:[[XTVariableDeclNode alloc] initWithName:@"__par_t" type:implPtr
                                                   initialiser:[[XTNewExprNode alloc] initWithClassName:implName
                                                                                              arguments:@[]
                                                                                               location:loc]
                                                      location:loc]];
        for (NSString* cn in caps)
            [st addObject:assign(member(@"__par_t", fieldOf(cn)), fieldRef(cn))];
        for (NSString* cn in tensorCaps)
            for (NSString* h in tensorHidden(cn))
                [st addObject:assign(member(@"__par_t", h), member(@"self", h))];
        // The fixed order's parts and range, shared by every piece (#2118).
        for (NSArray<NSString*>* r in treeRed)
            [st addObject:assign(member(@"__par_t", [@"__par_tp_" stringByAppendingString:r[1]]),
                                 member(@"self", [@"__par_tp_" stringByAppendingString:r[1]]))];
        if (treeRed.count)
            {
            [st addObject:assign(member(@"__par_t", @"__par_tbase"), member(@"self", @"__par_tbase"))];
            [st addObject:assign(member(@"__par_t", @"__par_tend"), member(@"self", @"__par_tend"))];
            }
        for (NSArray<NSString*>* r in reductions)
            {
            // An array reduction: a private copy of the array, every element
            // the operator's identity, `(T*)ParFnChunk.arrNew(bytes, fill)`.
            if (r.count > 2)
                {
                int64_t code = parArrCode(redTypes[r[1]], r[0]);
                // min and max: an identity per element, which a byte fill
                // cannot spell for signed elements (#143).
                BOOL mm = [r[0] isEqualToString:@"min"] || [r[0] isEqualToString:@"max"];
                XTASTNode* call = mm
                    ? [[XTMethodCallExprNode alloc]
                          initWithReceiver:ident(@"ParFnChunk")
                                methodName:@"arrNewFor"
                                 arguments:@[ cast(i64T, [[XTLiteralIntNode alloc] initWithValue:code location:loc]) ]
                                  location:loc]
                    : [[XTMethodCallExprNode alloc]
                    initWithReceiver:ident(@"ParFnChunk")
                          methodName:@"arrNew"
                           arguments:@[ cast(i64T, [[XTLiteralIntNode alloc] initWithValue:code >> 8 location:loc]),
                                        cast([self.typeTable typeForName:@"u32"],
                                             [[XTLiteralIntNode alloc] initWithValue:[r[0] isEqualToString:@"&"] ? 255 : 0
                                                                            location:loc]) ]
                            location:loc];
                [st addObject:assign(member(@"__par_t", fieldOf(r[1])), cast(redIvarType(r), call))];
                continue;
                }
            [st addObject:assign(member(@"__par_t", fieldOf(r[1])), startOf(r, fieldRef(r[1])))];
            }
        [st addObject:[[XTReturnNode alloc] initWithValues:@[ ident(@"__par_t") ] location:loc]];
        [methods addObject:[[XTMethodDeclNode alloc] initWithName:@"copyChunk" returnTypes:@[ chunkPtr ]
                                                       parameters:@[] isStatic:NO isVarArgs:NO
                                                             body:[[XTBlockNode alloc] initWithStatements:st location:loc]
                                                         location:loc]];
        }
    // Only read by the body: every use an element read (subBase, pfwNode).
    BOOL (^readsOnly)(NSString*) = ^BOOL(NSString* n) {
        NSUInteger r = [frame[@"refs"][n] unsignedIntegerValue];
        return r > 0 && r == [frame[@"subBase"][n] unsignedIntegerValue] && ![frame[@"memWritten"] containsObject:n];
    };
    // :constant(a, b): each name a captured array, or pointer to numbers,
    // the body only reads — the GPU may then hold it in constant memory.
    NSArray<NSString*>* constants = frame[@"constant"] ?: @[];
    for (NSString* cn in constants)
        {
        XTType* ct = frameTypes[cn];
        BOOL isArr = [caps containsObject:cn] && ([ct isKindOfClass:[XTArrayType class]] || parPrimPointee(ct) != nil);
        if (!isArr || !readsOnly(cn))
            {
            [self.diagnostics emitError:[NSString stringWithFormat:@"':constant(%@)': '%@' is not an array the '%@' block only "
                                                                     @"reads (a captured array or pointer to numbers, indexed "
                                                                     @"and never written)",
                                                                   cn, cn, label]
                                     at:loc];
            return nil;
            }
        }
    // gpuLength(k): the byte length of own ivar k when it is a captured array
    // (a GPU buffer), else -1. The GPU runtime sizes its buffers from this.
        {
        NSMutableArray<XTASTNode*>* st = [NSMutableArray array];
        XTType* i32T = [self.typeTable typeForName:@"i32"];
        NSUInteger j = 0;
        for (NSString* cn in caps)
            {
            XTType* t = frameTypes[cn];
            XTASTNode* bytes = nil;
            if ([t isKindOfClass:[XTArrayType class]] && ((XTArrayType*)t).elementCount > 0)
                {
                XTArrayType* at = (XTArrayType*)t;
                bytes = [[XTBinaryExprNode alloc]
                    initWithOp:XTBinaryOpMul
                          left:cast(i64T, [[XTLiteralIntNode alloc] initWithValue:parByteCount(at) location:loc])
                         right:cast(i64T, [[XTSizeofExprNode alloc] initWithOperand:at.elementType location:loc])
                      location:loc];
                }
            else if (parPrimPointee(t))
                {
                // A pointer to numbers, `simd:` or plain (par-blocks.md §3):
                // its length is asked of the runtime, which knows every
                // page-aligned block — a `simd:` array, or any numeric array
                // of 64 KB and more — and the bytes from the pointer to its
                // block's end, so a pointer offset by arithmetic is sized
                // right. A pointer into no such block answers -1 and keeps the
                // block on the CPU, as a plain pointer always did.
                XTType* pointerT = [self.typeTable typeForName:@"pointer"];
                bytes = [[XTMethodCallExprNode alloc]
                    initWithReceiver:ident(@"Par")
                          methodName:@"spanOf"
                           arguments:@[ cast(pointerT, fieldRef(cn)),
                                        cast(i64T, [[XTSizeofExprNode alloc] initWithOperand:parPrimPointee(t) location:loc]),
                                        [[XTLiteralBoolNode alloc] initWithBool:((XTPointerType*)t).isSimd location:loc] ]
                            location:loc];
                }
            else if (parStructPointee(t))
                {
                // A pointer to structs (#113): asked of the runtime the same
                // way, in the struct's size; an array of one under 64 KB is in
                // no registered block and keeps the block on the CPU.
                XTType* pointerT = [self.typeTable typeForName:@"pointer"];
                bytes = [[XTMethodCallExprNode alloc]
                    initWithReceiver:ident(@"Par")
                          methodName:@"spanOf"
                           arguments:@[ cast(pointerT, fieldRef(cn)),
                                        cast(i64T, [[XTSizeofExprNode alloc] initWithOperand:parStructPointee(t) location:loc]),
                                        [[XTLiteralBoolNode alloc] initWithBool:NO location:loc] ]
                            location:loc];
                }
            if (bytes)
                {
                XTASTNode* test = [[XTBinaryExprNode alloc]
                    initWithOp:XTBinaryOpEq
                          left:ident(@"__par_k")
                         right:cast(i32T, [[XTLiteralIntNode alloc] initWithValue:(int64_t)j location:loc])
                      location:loc];
                XTBlockNode* then = [[XTBlockNode alloc]
                    initWithStatements:@[ [[XTReturnNode alloc] initWithValues:@[ bytes ] location:loc] ]
                              location:loc];
                [st addObject:[[XTIfNode alloc] initWithCondition:test thenBlock:then elseBlock:nil location:loc]];
                }
            j++;
            }
        // A tensor's elements: its storage's bytes, taken at the site.
        NSUInteger hj = caps.count + reductions.count;
        for (NSString* cn in tensorCaps)
            {
            XTASTNode* test = [[XTBinaryExprNode alloc]
                initWithOp:XTBinaryOpEq
                      left:ident(@"__par_k")
                     right:cast(i32T, [[XTLiteralIntNode alloc] initWithValue:(int64_t)hj location:loc])
                  location:loc];
            XTBlockNode* then = [[XTBlockNode alloc]
                initWithStatements:@[ [[XTReturnNode alloc] initWithValues:@[ member(@"self", tensorHidden(cn)[1]) ]
                                                                  location:loc] ]
                          location:loc];
            [st addObject:[[XTIfNode alloc] initWithCondition:test thenBlock:then elseBlock:nil location:loc]];
            hj += tensorHidden(cn).count;
            }
        XTASTNode* none = [[XTBinaryExprNode alloc]
            initWithOp:XTBinaryOpSub
                  left:cast(i64T, [[XTLiteralIntNode alloc] initWithValue:0 location:loc])
                 right:cast(i64T, [[XTLiteralIntNode alloc] initWithValue:1 location:loc])
              location:loc];
        [st addObject:[[XTReturnNode alloc] initWithValues:@[ none ] location:loc]];
        XTParamNode* p = [[XTParamNode alloc] initWithType:i32T name:@"__par_k" location:loc];
        [methods addObject:[[XTMethodDeclNode alloc] initWithName:@"gpuLength" returnTypes:@[ i64T ]
                                                       parameters:@[ p ] isStatic:NO isVarArgs:NO
                                                             body:[[XTBlockNode alloc] initWithStatements:st location:loc]
                                                         location:loc]];
        // gpuReadsOnly(k): own ivar k is a captured array the body only reads,
        // so the runtime need not copy it back (bug 645).
        NSMutableArray<XTASTNode*>* ro = [NSMutableArray array];
        j = 0;
        for (NSString* cn in caps)
            {
            if (([frameTypes[cn] isKindOfClass:[XTArrayType class]] || parPrimPointee(frameTypes[cn]) ||
                 parStructPointee(frameTypes[cn])) &&
                readsOnly(cn))
                {
                XTASTNode* test = [[XTBinaryExprNode alloc]
                    initWithOp:XTBinaryOpEq
                          left:ident(@"__par_k")
                         right:cast(i32T, [[XTLiteralIntNode alloc] initWithValue:(int64_t)j location:loc])
                      location:loc];
                XTBlockNode* then = [[XTBlockNode alloc]
                    initWithStatements:@[ [[XTReturnNode alloc]
                                             initWithValues:@[ [[XTLiteralBoolNode alloc] initWithBool:YES location:loc] ]
                                                   location:loc] ]
                              location:loc];
                [ro addObject:[[XTIfNode alloc] initWithCondition:test thenBlock:then elseBlock:nil location:loc]];
                }
            j++;
            }
        hj = caps.count + reductions.count;
        for (NSString* cn in tensorCaps)
            {
            if (readsOnly(cn))
                {
                XTASTNode* test = [[XTBinaryExprNode alloc]
                    initWithOp:XTBinaryOpEq
                          left:ident(@"__par_k")
                         right:cast(i32T, [[XTLiteralIntNode alloc] initWithValue:(int64_t)hj location:loc])
                      location:loc];
                XTBlockNode* then = [[XTBlockNode alloc]
                    initWithStatements:@[ [[XTReturnNode alloc]
                                             initWithValues:@[ [[XTLiteralBoolNode alloc] initWithBool:YES location:loc] ]
                                                   location:loc] ]
                              location:loc];
                [ro addObject:[[XTIfNode alloc] initWithCondition:test thenBlock:then elseBlock:nil location:loc]];
                }
            hj += tensorHidden(cn).count;
            }
        if (ro.count > 0)
            {
            [ro addObject:[[XTReturnNode alloc]
                              initWithValues:@[ [[XTLiteralBoolNode alloc] initWithBool:NO location:loc] ]
                                    location:loc]];
            XTParamNode* pr = [[XTParamNode alloc] initWithType:i32T name:@"__par_k" location:loc];
            [methods addObject:[[XTMethodDeclNode alloc] initWithName:@"gpuReadsOnly"
                                                          returnTypes:@[ [self.typeTable typeForName:@"bool"] ]
                                                           parameters:@[ pr ] isStatic:NO isVarArgs:NO
                                                                 body:[[XTBlockNode alloc] initWithStatements:ro location:loc]
                                                             location:loc]];
            }
        // gpuWritesAllOwn(k): own ivar k is a captured array (or a pointer to
        // one) the body overwrites whole in its range, the shape gpuWritesAll
        // takes for a
        // global (a top-level `a[i] = e;` on the loop variable, the body
        // naming a nowhere else, no early exit, i never assigned), so its old
        // contents need not reach the device. The runtime checks the range
        // covers the whole array.
        NSMutableArray<XTASTNode*>* wo = [NSMutableArray array];
        // The loop's statements: its block's, or the one statement of a loop
        // written without braces (`for (u32 i in 0..N) out[i] = e;`).
        NSArray<XTASTNode*>* woStmts = [loop.body isKindOfClass:[XTBlockNode class]] ? ((XTBlockNode*)loop.body).statements
                                     : loop.body ? @[ loop.body ] : @[];
        j = 0;
        for (NSString* cn in caps)
            {
            BOOL wall = NO;
            if (([frameTypes[cn] isKindOfClass:[XTArrayType class]] || parPrimPointee(frameTypes[cn])) && !parF4Elements(frameTypes[cn])
                && gridDecls.count == 0 &&
                ![frame[@"exits"] boolValue] && ![written containsObject:iv.varName] &&
                [frame[@"refs"][cn] unsignedIntegerValue] == 1)
                for (XTASTNode* st in woStmts)
                    {
                    XTAssignExprNode* as = [st isKindOfClass:[XTExpressionStatementNode class]]
                                           && [((XTExpressionStatementNode*)st).expression isKindOfClass:[XTAssignExprNode class]]
                                               ? (XTAssignExprNode*)((XTExpressionStatementNode*)st).expression : nil;
                    XTSubscriptExprNode* sub = [as.lhs isKindOfClass:[XTSubscriptExprNode class]] ? (XTSubscriptExprNode*)as.lhs : nil;
                    if (as && as.assignOp == XTAssignOpAssign && sub
                        && [sub.base isKindOfClass:[XTIdentifierNode class]]
                        && [((XTIdentifierNode*)sub.base).identName isEqualToString:cn]
                        && [sub.index isKindOfClass:[XTIdentifierNode class]]
                        && [((XTIdentifierNode*)sub.index).identName isEqualToString:iv.varName])
                        wall = YES;
                    }
            if (wall)
                {
                XTASTNode* test = [[XTBinaryExprNode alloc]
                    initWithOp:XTBinaryOpEq
                          left:ident(@"__par_k")
                         right:cast(i32T, [[XTLiteralIntNode alloc] initWithValue:(int64_t)j location:loc])
                      location:loc];
                XTBlockNode* then = [[XTBlockNode alloc]
                    initWithStatements:@[ [[XTReturnNode alloc]
                                             initWithValues:@[ [[XTLiteralBoolNode alloc] initWithBool:YES location:loc] ]
                                                   location:loc] ]
                              location:loc];
                [wo addObject:[[XTIfNode alloc] initWithCondition:test thenBlock:then elseBlock:nil location:loc]];
                }
            j++;
            }
        if (wo.count > 0)
            {
            [wo addObject:[[XTReturnNode alloc]
                              initWithValues:@[ [[XTLiteralBoolNode alloc] initWithBool:NO location:loc] ]
                                    location:loc]];
            XTParamNode* pw = [[XTParamNode alloc] initWithType:i32T name:@"__par_k" location:loc];
            [methods addObject:[[XTMethodDeclNode alloc] initWithName:@"gpuWritesAllOwn"
                                                          returnTypes:@[ [self.typeTable typeForName:@"bool"] ]
                                                           parameters:@[ pw ] isStatic:NO isVarArgs:NO
                                                                 body:[[XTBlockNode alloc] initWithStatements:wo location:loc]
                                                             location:loc]];
            }
        }
    // gpuGlobal(name) / gpuGlobalBytes(name): where each global the body
    // uses lives and how big it is, by the name the Metal kernel's header
    // gives it. The runtime copies each one in and back, as a buffer.
        {
        NSDictionary* topVars = self.blkState[@"topVars"];
        NSMutableArray<NSString*>* globs = [NSMutableArray array];
        for (NSString* n in frame[@"outer"])
            {
            if (!topVars[n])
                continue;
            // An array reduction's global: the body reaches it through the
            // chunk's pointer, never by name.
            BOOL arr = NO;
            for (NSArray<NSString*>* r in reductions)
                if (r.count > 2 && [r[1] isEqualToString:n])
                    arr = YES;
            if (!arr)
                [globs addObject:n];
            }
        // The globals the helper functions this body calls read, transitively
        // (#2161): a read-only table a helper reads is bound by the runtime as
        // a read-only storage buffer (glob=), so gpuGlobal must name it too.
        NSMutableArray<NSString*>* helperGlobs = [NSMutableArray array];
        {
        NSMutableOrderedSet* calls = [NSMutableOrderedSet orderedSet];
        // Sorted the same way as the port's Parser.parSortStr: the walk's
        // order is not the tree's.
        XTParCollectNames(body, [NSMutableOrderedSet orderedSet], calls);
        NSDictionary* fnBodies = self.blkState[@"fnBodies"];
        NSMutableOrderedSet* seenFns = [NSMutableOrderedSet orderedSet];
        NSMutableArray<NSString*>* queue = [NSMutableArray arrayWithArray:[calls.array sortedArrayUsingSelector:@selector(compare:)]];
        while (queue.count)
            {
            NSString* fn = queue.firstObject;
            [queue removeObjectAtIndex:0];
            if ([seenFns containsObject:fn])
                continue;
            [seenFns addObject:fn];
            XTFunctionDeclNode* f = fnBodies[fn];
            if (!f || !f.body)
                continue;
            NSMutableOrderedSet* ids = [NSMutableOrderedSet orderedSet];
            NSMutableOrderedSet* cs = [NSMutableOrderedSet orderedSet];
            XTParCollectNames(f.body, ids, cs);
            for (NSString* n in [ids.array sortedArrayUsingSelector:@selector(compare:)])
                {
                XTType* t = topVars[n];
                if (!t || [globs containsObject:n] || [helperGlobs containsObject:n])
                    continue;
                // Only a table of kParTableBufBytes (1 KB) or more: one the
                // optimised kernel reads as a global buffer, bound read-only
                // by the runtime. A smaller table stays on the helper's
                // constant-data path (#2161).
                if (![t isKindOfClass:[XTArrayType class]])
                    continue;
                XTArrayType* at = (XTArrayType*)t;
                if ((uint64_t)at.elementCount * (uint64_t)at.elementType.byteWidth < 1024)
                    continue;
                [helperGlobs addObject:n];
                }
            for (NSString* c in [cs.array sortedArrayUsingSelector:@selector(compare:)])
                if (![seenFns containsObject:c])
                    [queue addObject:c];
            }
        [globs addObjectsFromArray:helperGlobs];
        }
        XTType* u8p = [XTPointerType pointerToType:[self.typeTable typeForName:@"u8"]];
        XTType* ptrT = [self.typeTable typeForName:@"pointer"];
        NSMutableArray<XTASTNode*>* addrSt = [NSMutableArray array];
        NSMutableArray<XTASTNode*>* sizeSt = [NSMutableArray array];
        NSMutableArray<XTASTNode*>* wallSt = [NSMutableArray array];
        NSMutableArray<XTASTNode*>* roSt = [NSMutableArray array];
        XTBlockNode* loopBody = [loop.body isKindOfClass:[XTBlockNode class]] ? (XTBlockNode*)loop.body : nil;
        for (NSString* g in globs)
            {
            XTASTNode* (^isName)(void) = ^XTASTNode*(void) {
                return [[XTCallExprNode alloc] initWithCallee:@"parSameName"
                                                    arguments:@[ ident(@"__par_name"),
                                                                 [[XTLiteralStringNode alloc] initWithString:g location:loc] ]
                                                     location:loc];
            };
            XTASTNode* target = ident(g);
            if ([topVars[g] isKindOfClass:[XTArrayType class]])
                target = [[XTSubscriptExprNode alloc] initWithBase:ident(g)
                                                             index:[[XTLiteralIntNode alloc] initWithValue:0 location:loc]
                                                          location:loc];
            XTASTNode* addr = cast(ptrT, [[XTUnaryExprNode alloc] initWithOp:XTUnaryOpAddrOf operand:target location:loc]);
            XTBlockNode* thenA = [[XTBlockNode alloc]
                initWithStatements:@[ [[XTReturnNode alloc] initWithValues:@[ addr ] location:loc] ] location:loc];
            [addrSt addObject:[[XTIfNode alloc] initWithCondition:isName() thenBlock:thenA elseBlock:nil location:loc]];
            // count * sizeof(element), not sizeof(g): sizeof is a u16, so a
            // global over 64 KB would come out wrapped (bug 615).
            XTASTNode* bytes = cast(i64T, [[XTSizeofExprNode alloc] initWithOperand:ident(g) location:loc]);
            if ([topVars[g] isKindOfClass:[XTArrayType class]] && ((XTArrayType*)topVars[g]).elementCount > 0)
                bytes = [[XTBinaryExprNode alloc]
                    initWithOp:XTBinaryOpMul
                          left:cast(i64T, [[XTLiteralIntNode alloc] initWithValue:parByteCount((XTArrayType*)topVars[g])
                                                                         location:loc])
                         right:cast(i64T, [[XTSizeofExprNode alloc] initWithOperand:((XTArrayType*)topVars[g]).elementType
                                                                           location:loc])
                      location:loc];
            XTBlockNode* thenS = [[XTBlockNode alloc]
                initWithStatements:@[ [[XTReturnNode alloc] initWithValues:@[ bytes ] location:loc] ] location:loc];
            [sizeSt addObject:[[XTIfNode alloc] initWithCondition:isName() thenBlock:thenS elseBlock:nil location:loc]];
            // gpuWritesAll(name): the body overwrites every element of this
            // array in its range, so the runtime need not copy it to the
            // device first (bug 645). Only the shape that cannot miss one: a
            // top-level `g[i] = e;` on the loop variable, the body naming g
            // nowhere else (so nothing reads it), no way to leave an
            // iteration early, and i never assigned. The runtime checks the
            // range covers the whole array.
            BOOL wall = NO;
            if (gridDecls.count == 0 && ![frame[@"exits"] boolValue] && ![written containsObject:iv.varName]
                && [topVars[g] isKindOfClass:[XTArrayType class]] && !parF4Elements(topVars[g])
                && [frame[@"refs"][g] unsignedIntegerValue] == 1)
                for (XTASTNode* st in loopBody.statements)
                    {
                    XTAssignExprNode* as = [st isKindOfClass:[XTExpressionStatementNode class]]
                                           && [((XTExpressionStatementNode*)st).expression isKindOfClass:[XTAssignExprNode class]]
                                               ? (XTAssignExprNode*)((XTExpressionStatementNode*)st).expression : nil;
                    XTSubscriptExprNode* sub = [as.lhs isKindOfClass:[XTSubscriptExprNode class]] ? (XTSubscriptExprNode*)as.lhs : nil;
                    if (as && as.assignOp == XTAssignOpAssign && sub
                        && [sub.base isKindOfClass:[XTIdentifierNode class]]
                        && [((XTIdentifierNode*)sub.base).identName isEqualToString:g]
                        && [sub.index isKindOfClass:[XTIdentifierNode class]]
                        && [((XTIdentifierNode*)sub.index).identName isEqualToString:iv.varName])
                        wall = YES;
                    }
            // A global only a helper reads is the kernel's to read, nothing
            // the block writes (a written one keeps the helper on the CPU).
            if ([topVars[g] isKindOfClass:[XTArrayType class]] && (readsOnly(g) || [helperGlobs containsObject:g]))
                {
                XTBlockNode* thenR = [[XTBlockNode alloc]
                    initWithStatements:@[ [[XTReturnNode alloc]
                                             initWithValues:@[ [[XTLiteralBoolNode alloc] initWithBool:YES location:loc] ]
                                                   location:loc] ]
                              location:loc];
                [roSt addObject:[[XTIfNode alloc] initWithCondition:isName() thenBlock:thenR elseBlock:nil location:loc]];
                }
            if (wall)
                {
                XTBlockNode* thenW = [[XTBlockNode alloc]
                    initWithStatements:@[ [[XTReturnNode alloc]
                                             initWithValues:@[ [[XTLiteralBoolNode alloc] initWithBool:YES location:loc] ]
                                                   location:loc] ]
                              location:loc];
                [wallSt addObject:[[XTIfNode alloc] initWithCondition:isName() thenBlock:thenW elseBlock:nil location:loc]];
                }
            }
        [addrSt addObject:[[XTReturnNode alloc]
                              initWithValues:@[ cast(ptrT, [[XTLiteralIntNode alloc] initWithValue:0 location:loc]) ]
                                    location:loc]];
        [sizeSt addObject:[[XTReturnNode alloc]
                              initWithValues:@[ [[XTBinaryExprNode alloc]
                                                   initWithOp:XTBinaryOpSub
                                                         left:cast(i64T, [[XTLiteralIntNode alloc] initWithValue:0 location:loc])
                                                        right:cast(i64T, [[XTLiteralIntNode alloc] initWithValue:1 location:loc])
                                                     location:loc] ]
                                    location:loc]];
        XTParamNode* pa = [[XTParamNode alloc] initWithType:u8p name:@"__par_name" location:loc];
        [methods addObject:[[XTMethodDeclNode alloc] initWithName:@"gpuGlobal" returnTypes:@[ ptrT ]
                                                       parameters:@[ pa ] isStatic:NO isVarArgs:NO
                                                             body:[[XTBlockNode alloc] initWithStatements:addrSt location:loc]
                                                         location:loc]];
        XTParamNode* pb = [[XTParamNode alloc] initWithType:u8p name:@"__par_name" location:loc];
        [methods addObject:[[XTMethodDeclNode alloc] initWithName:@"gpuGlobalBytes" returnTypes:@[ i64T ]
                                                       parameters:@[ pb ] isStatic:NO isVarArgs:NO
                                                             body:[[XTBlockNode alloc] initWithStatements:sizeSt location:loc]
                                                         location:loc]];
        if (roSt.count > 0)
            {
            [roSt addObject:[[XTReturnNode alloc]
                                initWithValues:@[ [[XTLiteralBoolNode alloc] initWithBool:NO location:loc] ]
                                      location:loc]];
            XTParamNode* pg = [[XTParamNode alloc] initWithType:u8p name:@"__par_name" location:loc];
            [methods addObject:[[XTMethodDeclNode alloc] initWithName:@"gpuReadsOnlyGlobal"
                                                          returnTypes:@[ [self.typeTable typeForName:@"bool"] ]
                                                           parameters:@[ pg ] isStatic:NO isVarArgs:NO
                                                                 body:[[XTBlockNode alloc] initWithStatements:roSt location:loc]
                                                             location:loc]];
            }
        if (wallSt.count > 0)
            {
            [wallSt addObject:[[XTReturnNode alloc]
                                  initWithValues:@[ [[XTLiteralBoolNode alloc] initWithBool:NO location:loc] ]
                                        location:loc]];
            XTParamNode* pw = [[XTParamNode alloc] initWithType:u8p name:@"__par_name" location:loc];
            [methods addObject:[[XTMethodDeclNode alloc] initWithName:@"gpuWritesAll"
                                                          returnTypes:@[ [self.typeTable typeForName:@"bool"] ]
                                                           parameters:@[ pw ] isStatic:NO isVarArgs:NO
                                                                 body:[[XTBlockNode alloc] initWithStatements:wallSt location:loc]
                                                             location:loc]];
            }
        }
    // parName(): what the block is called at run time (its device setting,
    // reports): its source name, or file:line for an unnamed block.
        {
        NSString* nm = parName ?: [NSString stringWithFormat:@"%@:%lu", loc.filename.lastPathComponent ?: @"?",
                                                             (unsigned long)loc.line];
        XTBlockNode* b = [[XTBlockNode alloc]
            initWithStatements:@[ [[XTReturnNode alloc]
                                     initWithValues:@[ [[XTLiteralStringNode alloc] initWithString:nm location:loc] ]
                                           location:loc] ]
                      location:loc];
        [methods addObject:[[XTMethodDeclNode alloc] initWithName:@"parName"
                                                      returnTypes:@[ [XTPointerType pointerToType:[self.typeTable typeForName:@"u8"]] ]
                                                       parameters:@[] isStatic:NO isVarArgs:NO body:b location:loc]];
        }
    // defaultDevice(): the block's :device(…), its developer's default device
    // (ParDevice's code), only when it has one; ParChunk's own returns 0.
    // A block with no :device takes --par-style's (threads: the CPU, gpu: the GPU).
    NSNumber* devCode = frame[@"device"] ?: (self.parDeviceDefault > 0 ? @(self.parDeviceDefault) : nil);
    if (devCode)
        {
        XTBlockNode* b = [[XTBlockNode alloc]
            initWithStatements:@[ [[XTReturnNode alloc]
                                     initWithValues:@[ [[XTLiteralIntNode alloc] initWithValue:[devCode longLongValue]
                                                                                   location:loc] ]
                                           location:loc] ]
                      location:loc];
        [methods addObject:[[XTMethodDeclNode alloc] initWithName:@"defaultDevice"
                                                      returnTypes:@[ [self.typeTable typeForName:@"i32"] ]
                                                       parameters:@[] isStatic:NO isVarArgs:NO body:b location:loc]];
        }
    // runsOnce(): true for a block that runs once per program run; only for those.
    if (frame[@"once"])
        {
        XTBlockNode* b = [[XTBlockNode alloc]
            initWithStatements:@[ [[XTReturnNode alloc]
                                     initWithValues:@[ [[XTLiteralBoolNode alloc] initWithBool:YES location:loc] ]
                                           location:loc] ]
                      location:loc];
        [methods addObject:[[XTMethodDeclNode alloc] initWithName:@"runsOnce"
                                                      returnTypes:@[ [self.typeTable typeForName:@"bool"] ]
                                                       parameters:@[] isStatic:NO isVarArgs:NO body:b location:loc]];
        }
    // gpuSource(): the kernel's GPU source. A placeholder string, unique per
    // block, that the lowering replaces with the printed kernel (or with ""
    // when the block cannot run on the GPU); `__XC_PAR_FAST_<n>__` for a
    // block whose goal is speed (the default), whose kernel may use fast maths.
        {
        // …then each reduction as `<field>=<op>;` (bug 645), so the kernel can
        // combine them on the device: field 0 is the object header, 1 and 2
        // lo and hi, then the captures, then the reductions in order.
        // The block's own name past `ParImpl$`, its file's tag and number
        // (#1795): what the lowering reads the tag back by. As the port.
        NSMutableString* tagText = [NSMutableString stringWithFormat:frame[@"fast"] ? @"__XC_PAR_FAST_%@__" : @"__XC_PAR_MSL_%@__",
                                                                    [implName substringFromIndex:8]];
        // …and `auto;` for a block --par-style=auto made from a plain loop: par-check
        // then demotes it to a serial run where it would have refused a
        // written one.
        if (frame[@"auto"])
            [tagText appendString:@"auto;"];
        // …and `scan;` for a pass of a rewritten :scan (#144): par-check
        // takes its chunks as apart.
        if (frame[@"scanpass"])
            [tagText appendString:@"scan;"];
        // An array reduction is `a<field>=<op>:<elements>;`: the Metal
        // printer sizes the kernel's threadgroup copy of the array from it.
        for (NSUInteger j = 0; j < reductions.count; j++)
            {
            if (reductions[j].count > 2)
                {
                int64_t code = parArrCode(redTypes[reductions[j][1]], reductions[j][0]);
                [tagText appendFormat:@"a%lu=%@:%lld;", (unsigned long)(3 + caps.count + j), reductions[j][0],
                                      (long long)((code >> 8) / (code & 15))];
                continue;
                }
            [tagText appendFormat:@"%lu=%@;", (unsigned long)(3 + caps.count + j), reductions[j][0]];
            }
        // …and `c<field>;` for each :constant capture, which the Metal
        // printer binds in the constant address space.
        for (NSString* cn in constants)
            [tagText appendFormat:@"c%lu;", (unsigned long)(3 + [caps indexOfObject:cn])];
        // …and a grid's width and height when they are constants (`gw=640;
        // gh=480;`): par-check then reads `640 * y + x` as the point's flat
        // index, which `W * y + x` with the captured width already is.
        NSArray<XTASTNode*>* gridExprs = frame[@"grid"];
        if (gridExprs.count >= 2)
            {
            BOOL okW = NO, okH = NO;
            int64_t gw = parFoldConstant(gridExprs[0], &okW);
            int64_t gh = parFoldConstant(gridExprs[1], &okH);
            if (okW && okH && gw > 0 && gh > 0)
                [tagText appendFormat:@"gw=%lld;gh=%lld;", gw, gh];
            }
        XTASTNode* lit = [[XTLiteralStringNode alloc] initWithString:tagText location:loc];
        XTBlockNode* b = [[XTBlockNode alloc]
            initWithStatements:@[ [[XTReturnNode alloc] initWithValues:@[ lit ] location:loc] ]
                      location:loc];
        [methods addObject:[[XTMethodDeclNode alloc] initWithName:@"gpuSource"
                                                      returnTypes:@[ [XTPointerType pointerToType:[self.typeTable typeForName:@"u8"]] ]
                                                       parameters:@[] isStatic:NO isVarArgs:NO body:b location:loc]];
        }
    // merge(other): fold another chunk's reductions into this one's.
        {
        NSMutableArray<XTASTNode*>* st = [NSMutableArray array];
        // The downcast only when there is something to fold: an unused `o`
        // reads as a never-used local to the analyser (-Wanalyze).
        if (reductions.count)
            [st addObject:[[XTVariableDeclNode alloc] initWithName:@"__par_o" type:implPtr
                                                       initialiser:cast(implPtr, ident(@"__par_other"))
                                                          location:loc]];
        for (NSArray<NSString*>* r in reductions)
            {
            // An array reduction: the other chunk's copy folded into this
            // one's array, and freed.
            if (r.count > 2)
                {
                XTType* u8p = [XTPointerType pointerToType:[self.typeTable typeForName:@"u8"]];
                XTASTNode* call = [[XTMethodCallExprNode alloc]
                    initWithReceiver:ident(@"ParFnChunk")
                          methodName:@"arrMerge"
                           arguments:@[ cast(u8p, member(@"self", fieldOf(r[1]))), cast(u8p, member(@"__par_o", fieldOf(r[1]))),
                                        cast(i64T, [[XTLiteralIntNode alloc] initWithValue:parArrCode(redTypes[r[1]], r[0])
                                                                                   location:loc]) ]
                            location:loc];
                [st addObject:stmt(call)];
                continue;
                }
            [st addObject:fold(r[0], fieldRef(r[1]), fieldRef(r[1]), member(@"__par_o", fieldOf(r[1])))];
            }
        // The fixed order holds only when every piece took it (#2118).
        if (treeRed.count)
            [st addObject:assign(member(@"self", @"__par_treed"),
                                 [[XTBinaryExprNode alloc] initWithOp:XTBinaryOpLogAnd left:member(@"self", @"__par_treed")
                                                                right:member(@"__par_o", @"__par_treed") location:loc])];
        XTParamNode* p = [[XTParamNode alloc] initWithType:chunkPtr name:@"__par_other" location:loc];
        [methods addObject:[[XTMethodDeclNode alloc] initWithName:@"merge" returnTypes:@[ [XTType voidType] ]
                                                       parameters:@[ p ] isStatic:NO isVarArgs:NO
                                                             body:[[XTBlockNode alloc] initWithStatements:st location:loc]
                                                         location:loc]];
        }
    // A run cut into tiles (#2118 part 3): treeBegin() before them, so the
    // block takes the tree unless a tile did not; treeGroup(lo, g) stores the
    // values of the 256-item group starting at item lo, held in chunk g's
    // reductions (a GPU tile's group partials), into the parts the site made.
    if (treeRed.count)
        {
        [methods addObject:[[XTMethodDeclNode alloc] initWithName:@"treeBegin" returnTypes:@[ [XTType voidType] ]
                                                       parameters:@[] isStatic:NO isVarArgs:NO
                                                             body:[[XTBlockNode alloc] initWithStatements:@[
                                                                      assign(member(@"self", @"__par_treed"),
                                                                             [[XTLiteralBoolNode alloc] initWithBool:YES location:loc]) ]
                                                                                                location:loc]
                                                         location:loc]];
        NSMutableArray<XTASTNode*>* st = [NSMutableArray array];
        [st addObject:[[XTVariableDeclNode alloc] initWithName:@"__par_o" type:implPtr
                                                   initialiser:cast(implPtr, ident(@"__par_g")) location:loc]];
        [st addObject:[[XTVariableDeclNode alloc] initWithName:@"__par_k" type:i64T
                                                   initialiser:[[XTBinaryExprNode alloc]
                                                                    initWithOp:XTBinaryOpDiv
                                                                          left:[[XTBinaryExprNode alloc] initWithOp:XTBinaryOpSub
                                                                                                               left:ident(@"__par_glo")
                                                                                                              right:member(@"self", @"__par_tbase")
                                                                                                           location:loc]
                                                                         right:[[XTLiteralIntNode alloc] initWithValue:256 location:loc]
                                                                      location:loc]
                                                      location:loc]];
        for (NSArray<NSString*>* r in treeRed)
            {
            XTASTNode* parts = cast([XTPointerType pointerToType:redTypes[r[1]]],
                                    cast([self.typeTable typeForName:@"pointer"], member(@"self", [@"__par_tp_" stringByAppendingString:r[1]])));
            XTASTNode* at = [[XTSubscriptExprNode alloc] initWithBase:parts index:ident(@"__par_k") location:loc];
            [st addObject:assign(at, member(@"__par_o", fieldOf(r[1])))];
            }
        XTParamNode* plo = [[XTParamNode alloc] initWithType:i64T name:@"__par_glo" location:loc];
        XTParamNode* pg = [[XTParamNode alloc] initWithType:chunkPtr name:@"__par_g" location:loc];
        [methods addObject:[[XTMethodDeclNode alloc] initWithName:@"treeGroup" returnTypes:@[ [XTType voidType] ]
                                                       parameters:@[ plo, pg ] isStatic:NO isVarArgs:NO
                                                             body:[[XTBlockNode alloc] initWithStatements:st location:loc]
                                                         location:loc]];
        }
    XTClassDeclNode* impl = [[XTClassDeclNode alloc] initWithName:implName
                                                       parentName:@"ParChunk"
                                                    protocolNames:@[]
                                                            ivars:ivars
                                                          methods:methods
                                                         location:loc];
    // The block's class: its run is the kernel (the lowering marks it).
    impl.isParBlock = YES;
    // Its site's number for Par.kept (below), which the class's name no
    // longer carries: the name counts the file's blocks (#1795), the site the
    // unit's.
    impl.parSite = counter + 1;
    XTASTNode* tensorGuard = nil;
    // Its captured tensors that are each a storage of their own (the par
    // check's tensor rule).
        {
        NSMutableSet<NSString*>* fresh = [NSMutableSet set];
        NSUInteger fnEnd = [self parFuseFnEnd];
        for (NSString* cn in caps)
            {
            XTType* t = frameTypes[cn];
            if (t.kind == XTTypeKindClass && [t.displayName hasPrefix:@"__tensor_"] && [self parTensorFresh:cn end:fnEnd])
                [fresh addObject:fieldOf(cn)];
            }
        // Two slices of one tensor split at the same place, `a&b` and `b&a`:
        // the block may write both (parTensorDisjoint). Two views of
        // different fresh locals, `a|b` and `b|a`: they share no storage
        // (parTensorRoot).
        for (NSString* a in caps)
            for (NSString* b in caps)
                {
                XTType* ta = frameTypes[a];
                XTType* tb = frameTypes[b];
                if ([a isEqualToString:b] || ta.kind != XTTypeKindClass || ![ta.displayName hasPrefix:@"__tensor_"] ||
                    tb.kind != XTTypeKindClass || ![tb.displayName hasPrefix:@"__tensor_"])
                    continue;
                if ([self parTensorDisjoint:a with:b end:fnEnd])
                    [fresh addObject:[NSString stringWithFormat:@"%@&%@", fieldOf(a), fieldOf(b)]];
                NSString* ra = [self parTensorRoot:a end:fnEnd];
                NSString* rb = [self parTensorRoot:b end:fnEnd];
                if (ra && rb && ![ra isEqualToString:rb] && !([ra isEqualToString:a] && [rb isEqualToString:b]))
                    [fresh addObject:[NSString stringWithFormat:@"%@|%@", fieldOf(a), fieldOf(b)]];
                }
        // A tensor expression's kernel (written by the compiler in the file
        // `<tensor>`, XTParser+TensorKernels): `*`, so the par check takes its
        // items as independent (each writes its own element of the result,
        // which the kernel's caller made sure no operand overlaps) and says
        // nothing about it.
        if ([loc.filename isEqualToString:@"<tensor>"])
            [fresh addObject:@"*"];
        impl.parFreshTensors = fresh.count ? fresh : nil;
        tensorGuard = [self parTensorGuardFor:caps types:frameTypes written:frame[@"memWritten"] fresh:fresh
                                      fieldOf:fieldOf at:loc];
        }
    [[self blkClasses] addObject:impl];

    // ── the site ──
    NSString* pv = [NSString stringWithFormat:@"$par%lu", (unsigned long)counter];
    NSMutableArray<XTASTNode*>* site = [NSMutableArray arrayWithArray:gridDecls];
    // A loop --par-style made a block of keeps the loop as written beside it:
    // the site runs `if (Par.kept(n)) { the block } else { the loop }`, and
    // par-check, which decides, puts its answer in place of the call, so a
    // demoted block costs nothing and its loop is built as --par-style=cpu
    // builds it. A grid of more points than its u32 index counts runs the
    // loop too. As the port.
    XTASTNode* plain = frame[@"plain"];
    NSMutableArray<XTASTNode*>* outer = site;
    if (plain)
        site = [NSMutableArray array];
    [site addObject:[[XTVariableDeclNode alloc] initWithName:pv type:implPtr
                                                 initialiser:[[XTNewExprNode alloc] initWithClassName:implName
                                                                                            arguments:@[]
                                                                                             location:loc]
                                                    location:loc]];
    for (NSString* cn in caps)
        {
        XTASTNode* v = ident(cn);
        if ([frameTypes[cn] isKindOfClass:[XTArrayType class]])
            v = [[XTUnaryExprNode alloc] initWithOp:XTUnaryOpAddrOf
                                            operand:[[XTSubscriptExprNode alloc] initWithBase:ident(cn)
                                                                                         index:[[XTLiteralIntNode alloc] initWithValue:0 location:loc]
                                                                                      location:loc]
                                           location:loc];
        [site addObject:assign(member(pv, fieldOf(cn)), v)];
        [self blkNoteIdentifierUse:cn at:loc];
        [self.pfwNoted addObject:cn];
        }
    // Each tensor's storage, offset and strides, for its GPU form. A tensor
    // with no storage yet (never made) leaves the elements null.
    for (NSString* cn in tensorCaps)
        {
        NSArray<NSString*>* h = tensorHidden(cn);
        XTASTNode* (^of)(NSString*) = ^XTASTNode*(NSString* m) {
            return [[XTMemberAccessNode alloc] initWithBase:ident(cn) memberName:m isArrow:NO location:loc];
        };
        XTASTNode* (^ofStorage)(NSString*) = ^XTASTNode*(NSString* m) {
            return [[XTMemberAccessNode alloc] initWithBase:of(@"_storage") memberName:m isArrow:NO location:loc];
        };
        XTType* ptrT = [self.typeTable typeForName:@"pointer"];
        XTASTNode* has = [[XTBinaryExprNode alloc] initWithOp:XTBinaryOpNeq
                                                         left:cast(ptrT, of(@"_storage"))
                                                        right:cast(ptrT, [[XTLiteralIntNode alloc] initWithValue:0 location:loc])
                                                     location:loc];
        XTType* dT = [XTPointerType pointerToType:parTensorElement(frameTypes[cn], self.typeTable)];
        XTBlockNode* set = [[XTBlockNode alloc]
            initWithStatements:@[ assign(member(pv, h[0]), cast(dT, ofStorage(@"data"))),
                                  assign(member(pv, h[1]), cast(i64T, ofStorage(@"bytes"))) ]
                      location:loc];
        [site addObject:[[XTIfNode alloc] initWithCondition:has thenBlock:set elseBlock:nil location:loc]];
        [site addObject:assign(member(pv, h[2]), of(@"_offset"))];
        for (NSUInteger k = 3; k < h.count; k++)
            [site addObject:assign(member(pv, h[k]),
                                   [[XTSubscriptExprNode alloc] initWithBase:of(@"_stride")
                                                                       index:[[XTLiteralIntNode alloc] initWithValue:(int64_t)(k - 3)
                                                                                                           location:loc]
                                                                    location:loc])];
        }
    for (NSArray<NSString*>* r in reductions)
        {
        // An array reduction's own chunk updates the array itself.
        if (r.count > 2)
            [site addObject:assign(member(pv, fieldOf(r[1])),
                                   [[XTUnaryExprNode alloc] initWithOp:XTUnaryOpAddrOf
                                                               operand:[[XTSubscriptExprNode alloc] initWithBase:ident(r[1])
                                                                                                            index:[[XTLiteralIntNode alloc] initWithValue:0 location:loc]
                                                                                                         location:loc]
                                                              location:loc])];
        else
            [site addObject:assign(member(pv, fieldOf(r[1])), startOf(r, ident(r[1])))];
        [self blkNoteIdentifierUse:r[1] at:loc];
        [self.pfwNoted addObject:r[1]];
        }
    XTASTNode* hi = cond.right;
    if (cond.op == XTBinaryOpLe)
        hi = [[XTBinaryExprNode alloc] initWithOp:XTBinaryOpAdd left:cast(i64T, hi)
                                            right:[[XTLiteralIntNode alloc] initWithValue:1 location:loc] location:loc];
    // The fixed order's parts (#2118): the range read once into locals, a
    // slot per 256-item chunk for each float reduction, handed to the block.
    XTASTNode* runLo = cast(i64T, iv.initialiser);
    XTASTNode* runHi = cast(i64T, hi);
    NSString* tlo = [NSString stringWithFormat:@"$partlo%lu", (unsigned long)counter];
    NSString* thi = [NSString stringWithFormat:@"$parthi%lu", (unsigned long)counter];
    NSString* tn = [NSString stringWithFormat:@"$partn%lu", (unsigned long)counter];
    NSString* (^tpOf)(NSArray<NSString*>*) = ^NSString*(NSArray<NSString*>* r) {
        return [NSString stringWithFormat:@"$partp%lu_%@", (unsigned long)counter, r[1]];
    };
    if (treeRed.count)
        {
        XTASTNode* one = [[XTLiteralIntNode alloc] initWithValue:1 location:loc];
        [site addObject:[[XTVariableDeclNode alloc] initWithName:tlo type:i64T initialiser:runLo location:loc]];
        [site addObject:[[XTVariableDeclNode alloc] initWithName:thi type:i64T initialiser:runHi location:loc]];
        XTASTNode* span = [[XTBinaryExprNode alloc] initWithOp:XTBinaryOpSub left:ident(thi) right:ident(tlo) location:loc];
        XTASTNode* chunks = [[XTBinaryExprNode alloc]
            initWithOp:XTBinaryOpDiv
                  left:[[XTBinaryExprNode alloc] initWithOp:XTBinaryOpAdd left:span
                                                      right:[[XTLiteralIntNode alloc] initWithValue:255 location:loc] location:loc]
                 right:[[XTLiteralIntNode alloc] initWithValue:256 location:loc]
              location:loc];
        XTASTNode* has = [[XTBinaryExprNode alloc] initWithOp:XTBinaryOpGt left:ident(thi) right:ident(tlo) location:loc];
        [site addObject:[[XTVariableDeclNode alloc] initWithName:tn type:i64T
                                                     initialiser:[[XTTernaryExprNode alloc] initWithCondition:has thenExpr:chunks
                                                                                                     elseExpr:cast(i64T, [[XTLiteralIntNode alloc] initWithValue:0 location:loc])
                                                                                                     location:loc]
                                                        location:loc]];
        for (NSArray<NSString*>* r in treeRed)
            {
            XTType* rt = redTypes[r[1]];
            XTASTNode* count = [[XTTernaryExprNode alloc] initWithCondition:[[XTBinaryExprNode alloc] initWithOp:XTBinaryOpGt left:ident(tn)
                                                                                                           right:cast(i64T, [[XTLiteralIntNode alloc] initWithValue:0 location:loc])
                                                                                                        location:loc]
                                                                   thenExpr:ident(tn)
                                                                   elseExpr:cast(i64T, one)
                                                                   location:loc];
            XTASTNode* mk = [[XTNewExprNode alloc] initWithClassName:rt.displayName arguments:@[] countExpr:count location:loc];
            [site addObject:[[XTVariableDeclNode alloc] initWithName:tpOf(r) type:[XTPointerType pointerToType:rt] initialiser:mk location:loc]];
            [site addObject:assign(member(pv, [@"__par_tp_" stringByAppendingString:r[1]]),
                                   cast([self.typeTable typeForName:@"u64"], cast([self.typeTable typeForName:@"pointer"], ident(tpOf(r)))))];
            }
        [site addObject:assign(member(pv, @"__par_tbase"), ident(tlo))];
        [site addObject:assign(member(pv, @"__par_tend"), ident(thi))];
        runLo = ident(tlo);
        runHi = ident(thi);
        }
    // A link of a chain (#862): the run is told the next statement is a
    // block, so it need not wait for this one or set its arrays aside.
    if (frame[@"chain"])
        [site addObject:stmt([[XTMethodCallExprNode alloc] initWithReceiver:ident(@"Par")
                                                                 methodName:@"chainNext"
                                                                  arguments:@[]
                                                                   location:loc])];
    if (!tensorGuard)
        {
        XTASTNode* run = [[XTMethodCallExprNode alloc] initWithReceiver:ident(@"Par")
                                                             methodName:@"run"
                                                              arguments:@[ ident(pv), runLo, runHi ]
                                                               location:loc];
        [site addObject:stmt(run)];
        }
    else
        {
        // Tensors the block writes that may overlap another it reads at the
        // same row (two views of one storage), or that repeat elements (a
        // broadcast): run on this thread, as the source reads, when they do
        // (parTensorGuardFor).
        NSString* plo = [NSString stringWithFormat:@"$parlo%lu", (unsigned long)counter];
        NSString* phi = [NSString stringWithFormat:@"$parhi%lu", (unsigned long)counter];
        [site addObject:[[XTVariableDeclNode alloc] initWithName:plo type:i64T initialiser:runLo location:loc]];
        [site addObject:[[XTVariableDeclNode alloc] initWithName:phi type:i64T initialiser:runHi location:loc]];
        // Through a ParChunk*, as Par.run calls it (cpuRun: the fixed order
        // when the block has one, #2118).
        XTASTNode* one = [[XTMethodCallExprNode alloc] initWithReceiver:cast(chunkPtr, ident(pv))
                                                             methodName:treeRed.count ? @"cpuRun" : @"run" arguments:@[]
                                                               location:loc];
        XTBlockNode* serial = [[XTBlockNode alloc] initWithStatements:@[ assign(member(pv, @"lo"), ident(plo)),
                                                                         assign(member(pv, @"hi"), ident(phi)), stmt(one) ]
                                                             location:loc];
        XTASTNode* run = [[XTMethodCallExprNode alloc] initWithReceiver:ident(@"Par")
                                                             methodName:@"run"
                                                              arguments:@[ ident(pv), ident(plo), ident(phi) ]
                                                               location:loc];
        XTBlockNode* threads = [[XTBlockNode alloc] initWithStatements:@[ stmt(run) ] location:loc];
        [site addObject:[[XTIfNode alloc] initWithCondition:tensorGuard thenBlock:serial elseBlock:threads location:loc]];
        }
    for (NSArray<NSString*>* r in reductions)
        {
        if (r.count > 2)
            continue;
        NSString* op = r[0];
        BOOL idem = [op isEqualToString:@"&"] || [op isEqualToString:@"|"] || [op isEqualToString:@"min"]
                    || [op isEqualToString:@"max"];
        if ([treeRed containsObject:r])
            {
            // The chunks by the fixed tree when every piece took it, else
            // the running value as before (a GPU's or a tile's run).
            XTASTNode* tree = [[XTMethodCallExprNode alloc] initWithReceiver:ident(@"Par") methodName:treeFn(@"tree", r)
                                                                  arguments:@[ ident(tpOf(r)), cast([self.typeTable typeForName:@"u64"], ident(tn)) ]
                                                                   location:loc];
            XTBlockNode* yes = [[XTBlockNode alloc] initWithStatements:@[ fold(op, ident(r[1]), ident(r[1]), tree) ] location:loc];
            XTBlockNode* no = [[XTBlockNode alloc] initWithStatements:@[ fold(op, ident(r[1]), ident(r[1]), member(pv, fieldOf(r[1]))) ]
                                                             location:loc];
            [site addObject:[[XTIfNode alloc] initWithCondition:member(pv, @"__par_treed") thenBlock:yes elseBlock:no location:loc]];
            [site addObject:[[XTDeleteNode alloc] initWithOperand:ident(tpOf(r)) location:loc]];
            continue;
            }
        [site addObject:idem ? assign(ident(r[1]), member(pv, fieldOf(r[1])))
                             : fold(op, ident(r[1]), ident(r[1]), member(pv, fieldOf(r[1])))];
        }
    if (!plain)
        return [[XTBlockNode alloc] initWithStatements:site location:loc];
    XTASTNode* kept = [[XTMethodCallExprNode alloc] initWithReceiver:ident(@"Par")
                                                          methodName:@"kept"
                                                           arguments:@[ cast([self.typeTable typeForName:@"u32"],
                                                                             [[XTLiteralIntNode alloc] initWithValue:(int64_t)counter location:loc]) ]
                                                            location:loc];
    NSArray<XTASTNode*>* gridSizes = frame[@"grid"];
    if (gridSizes)
        {
        XTASTNode* points = [[XTBinaryExprNode alloc] initWithOp:XTBinaryOpMul left:cast(i64T, ident(@"par$w"))
                                                           right:cast(i64T, ident(@"par$h")) location:loc];
        if (gridSizes.count == 3)
            points = [[XTBinaryExprNode alloc] initWithOp:XTBinaryOpMul left:points right:cast(i64T, ident(@"par$d")) location:loc];
        XTASTNode* fits = [[XTBinaryExprNode alloc] initWithOp:XTBinaryOpLe left:points
                                                         right:[[XTLiteralIntNode alloc] initWithValue:4294967295LL location:loc]
                                                      location:loc];
        kept = [[XTBinaryExprNode alloc] initWithOp:XTBinaryOpLogAnd left:kept right:fits location:loc];
        }
    XTBlockNode* blockSide = [[XTBlockNode alloc] initWithStatements:site location:loc];
    [outer addObject:[[XTIfNode alloc] initWithCondition:kept thenBlock:blockSide elseBlock:plain location:loc]];
    return [[XTBlockNode alloc] initWithStatements:outer location:loc];
    }

/****************************************************************************\
|* The run-time test that sends a block with tensors to one thread, or nil
|* when it needs none. The par check lets a block read another tensor of the
|* written one's element type at the written row, and write through a view;
|* both are sound when no two views of one storage differ in layout and no
|* written view repeats an element. So for each captured tensor the block
|* writes (memWritten) that is not fresh, `w.__repeats()` (a stride 0 over
|* more than one element), and for each other captured tensor of its element
|* type, unless both are fresh or the two are slices split at one place,
|* `w._storage == u._storage && !w.__like(u)` (`w._storage == u._storage` for
|* another rank). As the port's parTensorGuard.
\****************************************************************************/
- (nullable XTASTNode*)parTensorGuardFor:(NSArray<NSString*>*)caps
                                   types:(NSDictionary<NSString*, XTType*>*)types
                                 written:(nullable NSSet<NSString*>*)written
                                   fresh:(NSSet<NSString*>*)fresh
                                 fieldOf:(NSString* (^)(NSString*))fieldOf
                                      at:(XTSourceLocation*)loc
    {
    XTASTNode* guard = nil;
    XTASTNode* (^ident)(NSString*) = ^XTASTNode*(NSString* n) {
      return [[XTIdentifierNode alloc] initWithName:n location:loc];
    };
    XTASTNode* (^call)(NSString*, NSString*, NSArray<XTASTNode*>*) =
        ^XTASTNode*(NSString* r, NSString* m, NSArray<XTASTNode*>* args) {
          return [[XTMethodCallExprNode alloc] initWithReceiver:ident(r) methodName:m arguments:args location:loc];
        };
    XTASTNode* (^storage)(NSString*) = ^XTASTNode*(NSString* n) {
      return [[XTMemberAccessNode alloc] initWithBase:ident(n) memberName:@"_storage" isArrow:NO location:loc];
    };
    for (NSString* w in caps)
        {
        XTType* tw = types[w];
        if (![written containsObject:w] || tw.kind != XTTypeKindClass || ![tw.displayName hasPrefix:@"__tensor_"])
            continue;
        BOOL wFresh = [fresh containsObject:fieldOf(w)];
        NSMutableArray<XTASTNode*>* terms = [NSMutableArray array];
        // A view of a fresh local repeats no element.
        if (!wFresh && ![self parTensorRoot:w end:[self parFuseFnEnd]])
            [terms addObject:call(w, @"__repeats", @[])];
        NSString* we = [tw.displayName substringToIndex:tw.displayName.length - 1];
        for (NSString* u in caps)
            {
            XTType* tu = types[u];
            if ([u isEqualToString:w] || tu.kind != XTTypeKindClass || ![tu.displayName hasPrefix:@"__tensor_"])
                continue;
            if (![[tu.displayName substringToIndex:tu.displayName.length - 1] isEqualToString:we])
                continue;
            if ((wFresh && [fresh containsObject:fieldOf(u)]) ||
                [fresh containsObject:[NSString stringWithFormat:@"%@&%@", fieldOf(w), fieldOf(u)]] ||
                [fresh containsObject:[NSString stringWithFormat:@"%@|%@", fieldOf(w), fieldOf(u)]])
                continue;
            XTASTNode* same = [[XTBinaryExprNode alloc] initWithOp:XTBinaryOpEq left:storage(w) right:storage(u) location:loc];
            if ([tu.displayName isEqualToString:tw.displayName])
                same = [[XTBinaryExprNode alloc]
                    initWithOp:XTBinaryOpLogAnd
                          left:same
                         right:[[XTUnaryExprNode alloc] initWithOp:XTUnaryOpLogNot operand:call(w, @"__like", @[ ident(u) ]) location:loc]
                      location:loc];
            [terms addObject:same];
            }
        for (XTASTNode* t in terms)
            guard = guard ? [[XTBinaryExprNode alloc] initWithOp:XTBinaryOpLogOr left:guard right:t location:loc] : t;
        }
    return guard;
    }

@end
