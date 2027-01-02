/****************************************************************************\
|* XTSemanticAnalyzer+TensorExpr.m
|*
|* Element-wise tensor expressions. An operator, unary minus, a cast or a
|* Math function with a tensor operand is an element-wise expression: its
|* value is a new tensor of the broadcast shape, each element computed from
|* the operands' elements at its position, under the scalar rules of the
|* element types. A whole expression is one tree: a node whose operand is
|* such a node takes that node's tree in, so `Math.sqrt(a * b + c) - e` is
|* one tree with four operands, and one kernel (XTParser+TensorKernels.m)
|* computes it, with no tensor for the parts. A write into a view (`t[..,
|* ..] = v`) and a compound assignment (`t += v`) are trees too, written in
|* place.
|*
|* The first pass types each tree and records its signature; the driver has
|* the parse write the kernels and starts again; the second pass makes each
|* tree's root a call of its kernel (`operatorCall`, as an operator method's
|* call). Mirrored in the port's sema.
\****************************************************************************/
#import "XTSemanticAnalyzer+TensorExpr.h"
#import "XTSemanticAnalyzer+Private.h"
#import "XTSemanticAnalyzer+Overload.h"
#import "XTExprNodes.h"
#import "XTDeclNodes.h"
#import "XTType.h"
#import "XTTypeTable.h"
#import "XTPointerType.h"
#import "XTDiagnosticEngine.h"
#import "XTParser.h"
#import "XTParser+Private.h"
#import "XTStmtNodes.h"
#import "XTScope.h"
#import "XTSemanticAnalyzer+Analysis.h"

// One tree: its signature (prefix, XTParser+TensorKernels.m), operands, the
// type of its elements and its rank.
@interface XTTensorTree : NSObject
@property(nonatomic, copy) NSString* sig;
@property(nonatomic) NSMutableArray<XTASTNode*>* leaves;
@property(nonatomic) XTType* elem;
@property(nonatomic) NSInteger rank;
@property(nonatomic, copy, nullable) NSString* full;
// A conversion into block-scaled storage: a kernel of its own, never taken
// into a larger tree (its value is the encoded tensor, read as an operand).
@property(nonatomic) BOOL mxRoot;
@end

@implementation XTTensorTree
@end

@implementation XTSemanticAnalyzer (TensorExpr)

// The rank of a tensor value's type (`__tensor_<T>_<R>`), 0 for any other.
static NSInteger XTTensorTypeRank(XTType* _Nullable t)
    {
    if (!t || t.kind != XTTypeKindClass || [t isKindOfClass:[XTPointerType class]])
        return 0;
    NSString* n = t.displayName;
    if (![n hasPrefix:@"__tensor_"] || n.length < 12)
        return 0;
    unichar c = [n characterAtIndex:n.length - 1];
    return c >= '1' && c <= '8' ? c - '0' : 0;
    }

// A block-scaled tensor class (`__tensor_mx_<E>_<B>[_a<n>]_<R>`): its
// element name as a signature spells it (`mx$f4$32`); nil for any other type.
static NSString* _Nullable XTTensorMxElem(XTType* _Nullable t)
    {
    NSString* n = t.displayName;
    if (!XTTensorTypeRank(t) || ![n hasPrefix:@"__tensor_mx_"])
        return nil;
    NSString* body = [n substringWithRange:NSMakeRange(9, n.length - 11)];
    return [body stringByReplacingOccurrencesOfString:@"_" withString:@"$"];
    }

// An element type as a signature and a class name spell it.
static NSString* XTElemCanon(XTType* t)
    {
    if (t.kind == XTTypeKindFloat)
        return @"f32";
    if (t.kind == XTTypeKindDouble)
        return @"f64";
    return t.displayName;
    }

// The kinds of element: an integer (not bool, not an enum), a float (f64,
// f32 or a pack), bool.
static BOOL XTElemInt(XTType* _Nullable t)
    {
    return t && t.isInteger && t.kind != XTTypeKindBool && t.kind != XTTypeKindEnum && ![t isKindOfClass:[XTPointerType class]];
    }

static BOOL XTElemFloat(XTType* _Nullable t)
    {
    return t && (t.isFloating || t.isFloatPack) && ![t isKindOfClass:[XTPointerType class]];
    }

static BOOL XTElemNumeric(XTType* _Nullable t)
    {
    return XTElemInt(t) || XTElemFloat(t) || (t && t.kind == XTTypeKindBool && ![t isKindOfClass:[XTPointerType class]]);
    }

// Does every value of `a` convert exactly to `b`? Integers: to a wider one
// of the same signedness, or unsigned to a wider signed. Floats: the packs'
// rule. bool only to bool, and never between integers and floats.
static BOOL XTElemHolds(XTType* a, XTType* b)
    {
    if (a == b || [XTElemCanon(a) isEqualToString:XTElemCanon(b)])
        return YES;
    if (a.kind == XTTypeKindBool || b.kind == XTTypeKindBool)
        return NO;
    if (XTElemInt(a) && XTElemInt(b))
        return a.byteWidth < b.byteWidth && (a.isSigned == b.isSigned || !a.isSigned);
    if (!XTElemFloat(a) || !XTElemFloat(b))
        return NO;
    return [XTType packHolds:a in:b];
    }

static BOOL XTTensorIsLiteral(XTASTNode* n)
    {
    if (n.nodeKind == XTASTNodeKindLiteralInt)
        return !((XTLiteralIntNode*)n).isNil;
    if (n.nodeKind == XTASTNodeKindLiteralFloat || n.nodeKind == XTASTNodeKindLiteralBool)
        return YES;
    if (n.nodeKind == XTASTNodeKindUnaryExpr && ((XTUnaryExprNode*)n).op == XTUnaryOpNeg)
        {
        XTASTNode* o = ((XTUnaryExprNode*)n).operand;
        return o.nodeKind == XTASTNodeKindLiteralInt || o.nodeKind == XTASTNodeKindLiteralFloat;
        }
    return NO;
    }

- (XTType*)tensorTypeOf:(XTType*)elem rank:(NSInteger)rank
    {
    NSString* nm = [NSString stringWithFormat:@"__tensor_%@_%ld",
                                              [XTElemCanon(elem) stringByReplacingOccurrencesOfString:@"$" withString:@"_"], (long)rank];
    XTType* t = [self.typeTable typeForName:nm];
    if (!t)
        {
        t = [[XTType alloc] initWithKind:XTTypeKindClass displayName:nm];
        [self.typeTable registerType:t forName:nm];
        }
    return t;
    }

// A tensor type's element type: its class's `_get` result.
- (nullable XTType*)tensorElemOf:(XTType*)t
    {
    XTClassDeclNode* c = self.classesByName[t.displayName];
    for (XTMethodDeclNode* m in c.methods)
        if ([m.methodName isEqualToString:@"_get"] && m.returnTypes.count)
            return m.returnTypes[0];
    return nil;
    }

// The tree a node made, or nil. A conversion into block-scaled storage is
// a tensor to the trees around it, not a tree.
- (nullable XTTensorTree*)tensorTreeOf:(XTASTNode*)n
    {
    XTTensorTree* t = [self.tensorTrees objectForKey:n];
    return t.mxRoot ? nil : t;
    }

// The element type an operand gives: its tree's, a tensor's, or a scalar's.
- (nullable XTType*)tensorSideElem:(XTASTNode*)x
    {
    XTTensorTree* t = [self tensorTreeOf:x];
    if (t)
        return t.elem;
    if (XTTensorTypeRank(x.resolvedType))
        return [self tensorElemOf:x.resolvedType];
    return x.resolvedType;
    }

// A literal operand takes the element type of the tensor beside it, as a
// literal stored into an element does. NO after reporting one that cannot.
- (BOOL)tensorAdoptLiteral:(XTASTNode*)lit to:(XTType*)e
    {
    if (e.isFloatPack)
        {
        if (lit.nodeKind == XTASTNodeKindLiteralBool)
            return YES;
        [self packAdoptLiteral:lit to:e];
        return YES;
        }
    if ([self f64AdoptLiteral:lit to:e])
        return YES;
    if (XTElemInt(e))
        {
        BOOL neg = lit.nodeKind == XTASTNodeKindUnaryExpr;
        XTASTNode* v = neg ? ((XTUnaryExprNode*)lit).operand : lit;
        if (v.nodeKind == XTASTNodeKindLiteralFloat)
            {
            [self.diagnostics emitError:[NSString stringWithFormat:@"a literal for '%@' elements is an integer", XTElemCanon(e)]
                                     at:lit.location];
            return NO;
            }
        if (v.nodeKind != XTASTNodeKindLiteralInt)
            return YES;
        int64_t x = ((XTLiteralIntNode*)v).intValue;
        if (neg)
            x = -x;
        NSUInteger bits = e.byteWidth * 8;
        BOOL fits;
        if (bits >= 64)
            fits = e.isSigned || x >= 0;
        else if (e.isSigned)
            fits = x >= -(1LL << (bits - 1)) && x < (1LL << (bits - 1));
        else
            fits = x >= 0 && x < (1LL << bits);
        if (!fits)
            {
            [self.diagnostics emitError:[NSString stringWithFormat:@"%lld does not fit '%@' elements", (long long)x, XTElemCanon(e)]
                                     at:lit.location];
            return NO;
            }
        }
    return YES;
    }

// An operand as a tree: the tree its node made, taken into the larger one,
// or a leaf, a tensor (`t:<E>:<R>`) or a scalar (`s:<E>`) of type `as`.
- (XTTensorTree*)tensorOperand:(XTASTNode*)x as:(nullable XTType*)as
    {
    XTTensorTree* t = [self tensorTreeOf:x];
    if (t)
        {
        if (!self.tensorAbsorbed)
            self.tensorAbsorbed = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality |
                                                                    NSPointerFunctionsStrongMemory];
        [self.tensorAbsorbed addObject:x];
        return t;
        }
    XTTensorTree* l = [XTTensorTree new];
    l.leaves = [NSMutableArray arrayWithObject:x];
    NSInteger r = XTTensorTypeRank(x.resolvedType);
    l.rank = r;
    l.elem = as ?: (r ? [self tensorElemOf:x.resolvedType] : x.resolvedType);
    // A block-scaled tensor's elements read as f32; its leaf names its
    // format.
    NSString* mx = XTTensorMxElem(x.resolvedType);
    l.sig = r ? [NSString stringWithFormat:@"t:%@:%ld", mx ?: XTElemCanon(l.elem), (long)r]
              : [NSString stringWithFormat:@"s:%@", XTElemCanon(l.elem)];
    return l;
    }

// The routines of a small float the tree computes in.
- (void)tensorNotePack:(XTType*)t
    {
    if (t.isFloatPack)
        self.packRoutines |= t.packFlags ? 3 : 1;
    }

// One operand for each name a tree reads more than once (`x * x`, or a
// temporary fused in twice): a later read is `u:<k>`, operand k again, and
// passes no argument. `skip` arguments come before the operands (a write's
// destination). Not in a block-scaled kernel, which reads its operands its
// own way.
static void XTTensorShareNames(NSString* _Nonnull* _Nonnull full, NSArray<XTASTNode*>* _Nonnull* _Nonnull args, NSUInteger skip)
    {
    if ([*full rangeOfString:@"mx$"].location != NSNotFound)
        return;
    NSArray<NSString*>* tk = [*full componentsSeparatedByString:@" "];
    NSMutableArray<NSString*>* out = [NSMutableArray arrayWithObject:tk[0]];
    NSMutableArray<XTASTNode*>* kept = [NSMutableArray array];
    for (NSUInteger a = 0; a < skip && a < (*args).count; a++)
        [kept addObject:(*args)[a]];
    NSMutableDictionary<NSString*, NSNumber*>* seen = [NSMutableDictionary dictionary];
    NSUInteger leaf = 0;
    BOOL changed = NO;
    for (NSUInteger q = 1; q < tk.count; q++)
        {
        NSString* tok = tk[q];
        if (![tok hasPrefix:@"t:"] && ![tok hasPrefix:@"s:"])
            {
            [out addObject:tok];
            continue;
            }
        XTASTNode* x = skip + leaf < (*args).count ? (*args)[skip + leaf] : nil;
        leaf++;
        NSString* name = [x isKindOfClass:[XTIdentifierNode class]] ? ((XTIdentifierNode*)x).identName : nil;
        NSNumber* k = name ? seen[name] : nil;
        if (k)
            {
            [out addObject:[NSString stringWithFormat:@"u:%@", k]];
            changed = YES;
            continue;
            }
        if (name)
            seen[name] = @(kept.count - skip);
        [out addObject:tok];
        if (x)
            [kept addObject:x];
        }
    if (!changed)
        return;
    *full = [out componentsJoinedByString:@" "];
    *args = kept;
    }

// A node's tree is made: its type, and in the pass that has its kernel, the
// call of it. `args` are the call's arguments.
- (void)tensorFinish:(XTASTNode*)node tree:(XTTensorTree*)t full:(NSString*)full args:(NSArray<XTASTNode*>*)args
    {
    XTTensorShareNames(&full, &args, args.count > t.leaves.count ? args.count - t.leaves.count : 0);
    t.full = full;
    if (!self.tensorTrees)
        self.tensorTrees = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality |
                                                              NSPointerFunctionsStrongMemory
                                                 valueOptions:NSPointerFunctionsStrongMemory];
    [self.tensorTrees setObject:t forKey:node];
    [self.tensorAbsorbed removeObject:node];
    [self tensorNotePack:t.elem];
    for (XTASTNode* x in t.leaves)
        [self tensorNotePack:[self tensorSideElem:x]];
    // A block-scaled kernel reads and writes floats' bits and small floats
    // (FloatPack and its kinds, and TensorMx.xc).
    if ([full rangeOfString:@"mx$"].location != NSNotFound)
        self.packRoutines |= 7;
    if (![self.tensorKernelsGiven containsObject:full])
        return;
    // The expression's site last, `file:line`: XC_PAR_REPORT names the
    // kernel's blocks by it (xc_par_site).
    NSString* site = [NSString stringWithFormat:@"%@:%lu", node.location.filename.lastPathComponent ?: @"?", (unsigned long)node.location.line];
    NSMutableArray<XTASTNode*>* callArgs = [args mutableCopy];
    [callArgs addObject:[[XTLiteralStringNode alloc] initWithString:site location:node.location]];
    XTCallExprNode* call = [[XTCallExprNode alloc] initWithCallee:[@"__tk_" stringByAppendingString:[XTParser tensorKernelName:full]]
                                                        arguments:callArgs
                                                         location:node.location];
    // The operands were analysed with the expression, and what that
    // reported stands: analysed again as the call's arguments, they report
    // nothing more.
    NSUInteger mark = self.diagnostics.mark;
    BOOL fatal = self.diagnostics.hasFatalError;
    [self analyzeNode:call];
    [self.diagnostics truncateToCount:mark fatal:fatal];
    switch (node.nodeKind)
        {
    case XTASTNodeKindBinaryExpr:
        ((XTBinaryExprNode*)node).operatorCall = call;
        break;
    case XTASTNodeKindUnaryExpr:
        ((XTUnaryExprNode*)node).operatorCall = call;
        break;
    case XTASTNodeKindCastExpr:
        ((XTCastExprNode*)node).operatorCall = call;
        break;
    case XTASTNodeKindMethodCallExpr:
        ((XTMethodCallExprNode*)node).operatorCall = call;
        break;
    case XTASTNodeKindAssignExpr:
        ((XTAssignExprNode*)node).operatorCall = call;
        break;
    default:
        break;
        }
    }

// The type a cast of a mismatch suggests: f32 for floats that fit it, f64
// for the others, i64 for integers; the float's for an integer and a float.
static NSString* XTSuggestElem(XTType* a, XTType* b)
    {
    if (XTElemInt(a) && XTElemInt(b))
        return @"i64";
    if (!XTElemFloat(a))
        return XTElemCanon(b);
    if (!XTElemFloat(b))
        return XTElemCanon(a);
    return (a.kind == XTTypeKindDouble || b.kind == XTTypeKindDouble) ? @"f64" : @"f32";
    }

// An operand's type as a message names it: the tensor's, or the scalar's.
- (NSString*)tensorOperandName:(XTASTNode*)x
    {
    XTTensorTree* t = [self tensorTreeOf:x];
    if (t)
        return [self tensorTypeOf:t.elem rank:t.rank].displayName;
    if (XTElemNumeric(x.resolvedType))
        return XTElemCanon(x.resolvedType);
    return x.resolvedType.displayName ?: @"?";
    }

// The common element type of two operands, or nil after reporting there is none.
- (nullable XTType*)tensorCommon:(XTASTNode*)l elem:(XTType*)le with:(XTASTNode*)r elem:(XTType*)re
                            rank:(NSInteger)rank at:(XTSourceLocation*)loc
    {
    if (XTElemHolds(le, re))
        return re;
    if (XTElemHolds(re, le))
        return le;
    NSString* sug = [NSString stringWithFormat:@"__tensor_%@_%ld", XTSuggestElem(le, re), (long)rank];
    [self.diagnostics emitError:[NSString stringWithFormat:@"'%@' and '%@' have no common element type: neither holds every value "
                                                           @"of the other; cast one, as in (%@)x",
                                                           [self tensorOperandName:l], [self tensorOperandName:r], sug]
                             at:loc];
    return nil;
    }

// Two operands' elements, a literal taking the other's type. NO after an error.
- (BOOL)tensorPair:(XTASTNode*)l :(XTASTNode*)r le:(XTType* _Nullable*)le re:(XTType* _Nullable*)re
    {
    *le = [self tensorSideElem:l];
    *re = [self tensorSideElem:r];
    BOOL lt = [self tensorTreeOf:l] || XTTensorTypeRank(l.resolvedType);
    BOOL rt = [self tensorTreeOf:r] || XTTensorTypeRank(r.resolvedType);
    for (int side = 0; side < 2; side++)
        {
        XTASTNode* x = side ? r : l;
        BOOL isT = side ? rt : lt;
        if (isT || XTElemNumeric(x.resolvedType))
            continue;
        [self.diagnostics emitError:[NSString stringWithFormat:@"a tensor expression takes tensors and numbers, not '%@'",
                                                               x.resolvedType.displayName ?: @"?"]
                                 at:x.location];
        return NO;
        }
    if (!lt && XTTensorIsLiteral(l) && *re)
        {
        if (![self tensorAdoptLiteral:l to:*re])
            return NO;
        *le = *re;
        }
    if (!rt && XTTensorIsLiteral(r) && *le)
        {
        if (![self tensorAdoptLiteral:r to:*le])
            return NO;
        *re = *le;
        }
    return *le && *re;
    }

static NSString* XTTensorBinarySpelling(XTBinaryOp op)
    {
    switch (op)
        {
    case XTBinaryOpAdd: return @"+";
    case XTBinaryOpSub: return @"-";
    case XTBinaryOpMul: return @"*";
    case XTBinaryOpDiv: return @"/";
    case XTBinaryOpMod: return @"%";
    case XTBinaryOpEq: return @"==";
    case XTBinaryOpNeq: return @"!=";
    case XTBinaryOpLt: return @"<";
    case XTBinaryOpGt: return @">";
    case XTBinaryOpLe: return @"<=";
    case XTBinaryOpGe: return @">=";
    case XTBinaryOpBitAnd: return @"&";
    case XTBinaryOpBitOr: return @"|";
    case XTBinaryOpBitXor: return @"^";
    case XTBinaryOpShl: return @"<<";
    case XTBinaryOpShr: return @">>";
    case XTBinaryOpLogAnd: return @"&&";
    case XTBinaryOpLogOr: return @"||";
    default: return @"?";
        }
    }

// The tree of `l op r`, op a binary spelling (`+`, `<`, …), or nil after an
// error. Shared by binary operators, compound assignment and Math.pow.
- (nullable XTTensorTree*)tensorTreeOp:(NSString*)op left:(XTASTNode*)l right:(XTASTNode*)r
                                  lsig:(nullable XTTensorTree*)lt at:(XTSourceLocation*)loc
    {
    XTType* le = nil;
    XTType* re = nil;
    if (![self tensorPair:l :r le:&le re:&re])
        return nil;
    NSInteger rank = MAX([self tensorTreeOf:l] ? [self tensorTreeOf:l].rank : XTTensorTypeRank(l.resolvedType),
                         [self tensorTreeOf:r] ? [self tensorTreeOf:r].rank : XTTensorTypeRank(r.resolvedType));
    if (lt)
        rank = MAX(rank, lt.rank);
    BOOL cmp = [@[ @"==", @"!=", @"<", @">", @"<=", @">=" ] containsObject:op];
    XTType* c = [self tensorCommon:l elem:le with:r elem:re rank:rank at:loc];
    if (!c)
        return nil;
    if (c.kind == XTTypeKindBool && !([op isEqualToString:@"=="] || [op isEqualToString:@"!="]))
        {
        [self.diagnostics emitError:[NSString stringWithFormat:@"bool elements take only == and !=, not '%@'", op] at:loc];
        return nil;
        }
    if ([op isEqualToString:@"%"] && !XTElemInt(c))
        {
        [self.diagnostics emitError:[NSString stringWithFormat:@"'%%' takes integer elements, not '%@'", XTElemCanon(c)] at:loc];
        return nil;
        }
    XTTensorTree* a = lt ?: [self tensorOperand:l as:le];
    XTTensorTree* b = [self tensorOperand:r as:re];
    XTTensorTree* t = [XTTensorTree new];
    t.sig = [NSString stringWithFormat:@"%@:%@ %@ %@", op, XTElemCanon(c), a.sig, b.sig];
    t.leaves = [NSMutableArray arrayWithArray:a.leaves];
    [t.leaves addObjectsFromArray:b.leaves];
    t.elem = cmp ? [XTType boolType] : c;
    t.rank = rank;
    [self tensorNotePack:c];
    return t;
    }

- (BOOL)tensorExprBinary:(XTBinaryExprNode*)node
    {
    XTASTNode* l = node.left;
    XTASTNode* r = node.right;
    NSInteger lr = XTTensorTypeRank(l.resolvedType);
    NSInteger rr = XTTensorTypeRank(r.resolvedType);
    if (!lr && !rr)
        return NO;
    XTType* tt = lr ? l.resolvedType : r.resolvedType;
    NSString* op = XTTensorBinarySpelling(node.op);
    BOOL ok = node.op == XTBinaryOpAdd || node.op == XTBinaryOpSub || node.op == XTBinaryOpMul || node.op == XTBinaryOpDiv ||
              node.op == XTBinaryOpMod || node.op == XTBinaryOpEq || node.op == XTBinaryOpNeq || node.op == XTBinaryOpLt ||
              node.op == XTBinaryOpGt || node.op == XTBinaryOpLe || node.op == XTBinaryOpGe;
    if (!ok)
        {
        [self.diagnostics emitError:[NSString stringWithFormat:@"'%@' does not take '%@': a tensor expression takes + - * / %%, "
                                                               @"the comparisons, unary -, casts and Math functions",
                                                               tt.displayName, op]
                                 at:node.location];
        node.resolvedType = tt;
        return YES;
        }
    XTTensorTree* t = [self tensorTreeOp:op left:l right:r lsig:nil at:node.location];
    if (!t)
        {
        node.resolvedType = tt;
        return YES;
        }
    node.resolvedType = [self tensorTypeOf:t.elem rank:t.rank];
    [self tensorFinish:node tree:t full:[@"new " stringByAppendingString:t.sig] args:t.leaves];
    return YES;
    }

- (BOOL)tensorExprUnary:(XTUnaryExprNode*)node
    {
    XTASTNode* x = node.operand;
    NSInteger rank = XTTensorTypeRank(x.resolvedType);
    if (!rank)
        return NO;
    // `&t` and `*p` keep their meaning; `~`, `!` and `+` are refused.
    if (node.op != XTUnaryOpNeg && node.op != XTUnaryOpBitNot && node.op != XTUnaryOpLogNot && node.op != XTUnaryOpPlus)
        return NO;
    if (node.op != XTUnaryOpNeg)
        {
        [self.diagnostics emitError:[NSString stringWithFormat:@"'%@' takes no prefix operator but '-' in a tensor expression",
                                                               x.resolvedType.displayName]
                                 at:node.location];
        node.resolvedType = x.resolvedType;
        return YES;
        }
    XTTensorTree* a = [self tensorTreeOf:x] ?: [self tensorOperand:x as:nil];
    if (a.elem.kind == XTTypeKindBool)
        {
        [self.diagnostics emitError:@"bool elements take no unary '-'" at:node.location];
        node.resolvedType = x.resolvedType;
        return YES;
        }
    if ([self tensorTreeOf:x])
        [self tensorOperand:x as:nil];
    XTTensorTree* t = [XTTensorTree new];
    t.sig = [NSString stringWithFormat:@"neg:%@ %@", XTElemCanon(a.elem), a.sig];
    t.leaves = [a.leaves mutableCopy];
    t.elem = a.elem;
    t.rank = a.rank;
    node.resolvedType = [self tensorTypeOf:t.elem rank:t.rank];
    [self tensorFinish:node tree:t full:[@"new " stringByAppendingString:t.sig] args:t.leaves];
    return YES;
    }

- (BOOL)tensorExprCast:(XTCastExprNode*)node
    {
    NSInteger rank = XTTensorTypeRank(node.castType);
    if (!rank)
        {
        // A cast to a number type does not convert a tensor: the tensor form,
        // `(tensor<E, R>)t`, converts its elements. As the port.
        XTType* to = node.castType;
        NSInteger tr = XTTensorTypeRank(node.operand.resolvedType);
        if (!tr || !to || !(to.isInteger || to.isFloating || to.isFloatPack))
            return NO;
        [self.diagnostics emitError:[NSString stringWithFormat:@"a cast to '%@' does not convert the tensor '%@': cast to "
                                                               @"'tensor<%@, %ld>' to convert its elements",
                                                               to.displayName, node.operand.resolvedType.displayName,
                                                               to.displayName, (long)tr]
                                 at:node.location];
        node.resolvedType = to;
        return YES;
        }
    XTASTNode* x = node.operand;
    NSInteger xr = XTTensorTypeRank(x.resolvedType);
    if (!xr)
        {
        [self.diagnostics emitError:[NSString stringWithFormat:@"a cast to '%@' takes a tensor, not '%@'",
                                                               node.castType.displayName, x.resolvedType.displayName ?: @"?"]
                                 at:node.location];
        return YES;
        }
    if (xr != rank)
        {
        [self.diagnostics emitError:[NSString stringWithFormat:@"a cast to '%@' keeps the rank: it takes a tensor of rank %ld, not "
                                                               @"'%@'",
                                                               node.castType.displayName, (long)rank, x.resolvedType.displayName]
                                 at:node.location];
        return YES;
        }
    XTType* to = [self tensorElemOf:node.castType];
    if (!to)
        return YES;
    // Into block-scaled storage: the kernel encodes the operand's values a
    // block at a time (its tree computes them), and the result is a tensor
    // to any tree around it.
    NSString* mx = XTTensorMxElem(node.castType);
    XTTensorTree* a = [self tensorOperand:x as:nil];
    XTTensorTree* t = [XTTensorTree new];
    t.sig = [NSString stringWithFormat:@"cast:%@ %@", mx ?: XTElemCanon(to), a.sig];
    t.leaves = [a.leaves mutableCopy];
    t.elem = to;
    t.rank = rank;
    t.mxRoot = mx != nil;
    [self tensorFinish:node tree:t full:[@"new " stringByAppendingString:t.sig] args:t.leaves];
    return YES;
    }

- (BOOL)tensorExprMath:(XTMethodCallExprNode*)node
    {
    if (node.receiver.nodeKind != XTASTNodeKindIdentifier ||
        ![((XTIdentifierNode*)node.receiver).identName isEqualToString:@"Math"])
        return NO;
    NSString* name = node.methodName;
    NSArray<NSString*>* floats = @[ @"sqrt", @"exp", @"ln", @"sin", @"cos", @"tan", @"atan", @"abs", @"pow" ];
    if (node.arguments.count == 0 || node.arguments.count > 2)
        return NO;
    // The arguments, analysed to see whether one is a tensor; when none is,
    // what that reported goes, and the call's own analysis reports it.
    NSUInteger mark = self.diagnostics.mark;
    BOOL fatal = self.diagnostics.hasFatalError;
    BOOL any = NO;
    for (XTASTNode* a in node.arguments)
        {
        [self analyzeNode:a];
        if (XTTensorTypeRank(a.resolvedType))
            any = YES;
        }
    if (!any)
        {
        [self.diagnostics truncateToCount:mark fatal:fatal];
        return NO;
        }
    // The receiver names the class, typed as the call's own analysis types it.
    [self analyzeNode:node.receiver];
    XTASTNode* x = node.arguments[0];
    XTType* tt = x.resolvedType;
    if (![floats containsObject:name] || node.arguments.count != ([name isEqualToString:@"pow"] ? 2u : 1u))
        {
        [self.diagnostics emitError:[NSString stringWithFormat:@"Math.%@ has no tensor form; the tensor forms are sqrt, exp, ln, sin, "
                                                               @"cos, tan, atan and abs of one tensor, and pow of two operands",
                                                               name]
                                 at:node.location];
        node.resolvedType = tt;
        return YES;
        }
    XTTensorTree* t = nil;
    if ([name isEqualToString:@"pow"])
        {
        XTTensorTree* p = [self tensorTreeOp:@"*" left:x right:node.arguments[1] lsig:nil at:node.location];
        if (!p)
            {
            node.resolvedType = XTTensorTypeRank(tt) ? tt : node.arguments[1].resolvedType;
            return YES;
            }
        // The product's tree, with pow in place of `*`.
        NSRange sp = [p.sig rangeOfString:@" "];
        t = p;
        t.sig = [NSString stringWithFormat:@"fn:pow:%@%@", XTElemCanon(p.elem), [p.sig substringFromIndex:sp.location]];
        }
    else
        {
        XTTensorTree* a = [self tensorTreeOf:x] ?: [self tensorOperand:x as:nil];
        XTType* e = a.elem;
        BOOL fl = XTElemFloat(e);
        BOOL in = [name isEqualToString:@"abs"] && XTElemInt(e) && e.isSigned && e.byteWidth <= 4;
        if (!fl && !in)
            {
            [self.diagnostics emitError:[NSString stringWithFormat:@"Math.%@ takes tensors of f64, f32, f16, bf16, f8 or f4%@, not '%@'",
                                                                   name, [name isEqualToString:@"abs"] ? @", or i8, i16 or i32" : @"",
                                                                   [self tensorOperandName:x]]
                                     at:node.location];
            node.resolvedType = tt;
            return YES;
            }
        if ([self tensorTreeOf:x])
            [self tensorOperand:x as:nil];
        t = [XTTensorTree new];
        t.sig = [NSString stringWithFormat:@"fn:%@:%@ %@", name, XTElemCanon(e), a.sig];
        t.leaves = [a.leaves mutableCopy];
        t.elem = e;
        t.rank = a.rank;
        }
    if (!XTElemFloat(t.elem))
        {
        if (![name isEqualToString:@"abs"])
            {
            [self.diagnostics emitError:[NSString stringWithFormat:@"Math.%@ takes tensors of f64, f32, f16, bf16, f8 or f4, not '%@'",
                                                                   name, [self tensorOperandName:x]]
                                     at:node.location];
            node.resolvedType = tt;
            return YES;
            }
        }
    node.resolvedType = [self tensorTypeOf:t.elem rank:t.rank];
    [self tensorFinish:node tree:t full:[@"new " stringByAppendingString:t.sig] args:t.leaves];
    return YES;
    }

/****************************************************************************\
|* `a.matmul(b)` and `c.matmul(a, b)` with a block-scaled operand: the
|* product of its conversion to f32 (f64 when the other operand is f64),
|* each conversion a kernel that decodes it block by block. The call becomes
|* that of the converted operands (`operatorCall`). An mx destination is
|* refused: `c[.., ..] = a.matmul(b)` encodes the product block by block.
|* As the port.
\****************************************************************************/
- (BOOL)tensorMatmulMx:(XTMethodCallExprNode*)node
    {
    if (![node.methodName isEqualToString:@"matmul"] || node.arguments.count == 0 || node.arguments.count > 2)
        return NO;
    NSUInteger mark = self.diagnostics.mark;
    BOOL fatal = self.diagnostics.hasFatalError;
    [self analyzeNode:node.receiver];
    for (XTASTNode* a in node.arguments)
        [self analyzeNode:a];
    NSMutableArray<XTASTNode*>* ops = [NSMutableArray arrayWithObject:node.receiver];
    [ops addObjectsFromArray:node.arguments];
    BOOL any = NO;
    BOOL f64 = NO;
    for (XTASTNode* x in ops)
        {
        if (XTTensorTypeRank(x.resolvedType) != 2)
            continue;
        if (XTTensorMxElem(x.resolvedType))
            any = YES;
        else if ([x.resolvedType.displayName isEqualToString:@"__tensor_f64_2"])
            f64 = YES;
        }
    if (!any)
        {
        [self.diagnostics truncateToCount:mark fatal:fatal];
        return NO;
        }
    if (node.arguments.count == 2 && XTTensorMxElem(node.receiver.resolvedType))
        {
        [self.diagnostics emitError:[NSString stringWithFormat:@"c.matmul(a, b) does not write into the block-scaled tensor '%@' "
                                                               @"yet: c[.., ..] = a.matmul(b) encodes the product block by block",
                                                               node.receiver.resolvedType.displayName]
                                 at:node.location];
        node.resolvedType = [XTType voidType];
        return YES;
        }
    XTType* to = [self tensorTypeOf:f64 ? [XTType doubleType] : [XTType floatType] rank:2];
    NSMutableArray<XTASTNode*>* conv = [NSMutableArray array];
    for (XTASTNode* x in ops)
        [conv addObject:XTTensorMxElem(x.resolvedType) ? [[XTCastExprNode alloc] initWithType:to operand:x location:x.location] : x];
    XTMethodCallExprNode* call = [[XTMethodCallExprNode alloc] initWithReceiver:conv[0]
                                                                     methodName:@"matmul"
                                                                      arguments:[conv subarrayWithRange:NSMakeRange(1, conv.count - 1)]
                                                                       location:node.location];
    // The operands were analysed above, and what that reported stands.
    mark = self.diagnostics.mark;
    fatal = self.diagnostics.hasFatalError;
    [self analyzeNode:call];
    [self.diagnostics truncateToCount:mark fatal:fatal];
    node.operatorCall = call;
    node.resolvedType = call.resolvedType;
    return YES;
    }

- (BOOL)tensorExprAssign:(XTAssignExprNode*)node
    {
    XTASTNode* lhs = node.lhs;
    XTASTNode* base = nil;
    BOOL slice = NO;
    if (lhs.nodeKind == XTASTNodeKindSliceExpr)
        {
        base = ((XTSliceExprNode*)lhs).base;
        slice = YES;
        }
    else if (lhs.nodeKind == XTASTNodeKindSubscriptExpr)
        {
        XTSubscriptExprNode* s = (XTSubscriptExprNode*)lhs;
        base = s.base;
        BOOL range = [s.index isKindOfClass:[XTRangeExprNode class]];
        for (XTASTNode* x in s.extraIndices ?: @[])
            if ([x isKindOfClass:[XTRangeExprNode class]])
                range = YES;
        slice = range;
        }
    XTASTNode* dest = nil;
    if (slice && XTTensorTypeRank(base.resolvedType))
        {
        // The view the slice gives, as it would be read.
        XTASTNode* prev = self.operatorIndexTarget;
        self.operatorIndexTarget = nil;
        BOOL wasWrite = self.tensorMxWrite;
        self.tensorMxWrite = YES;
        [self analyzeNode:lhs];
        self.tensorMxWrite = wasWrite;
        self.operatorIndexTarget = prev;
        dest = lhs;
        }
    else if (!slice && node.assignOp != XTAssignOpAssign && XTTensorTypeRank(lhs.resolvedType))
        dest = lhs;
    if (!dest)
        return NO;
    node.resolvedType = [XTType voidType];
    XTType* dt = dest.resolvedType;
    NSInteger drank = XTTensorTypeRank(dt);
    if (!drank)
        return YES;
    XTType* de = [self tensorElemOf:dt];
    XTASTNode* v = node.rhs;
    XTTensorTree* t = nil;
    if (node.assignOp == XTAssignOpAssign)
        {
        XTType* ve = [self tensorSideElem:v];
        if (!XTTensorTypeRank(v.resolvedType) && ![self tensorTreeOf:v])
            {
            if (!XTElemNumeric(v.resolvedType))
                {
                [self.diagnostics emitError:[NSString stringWithFormat:@"a tensor expression takes tensors and numbers, not '%@'",
                                                                       v.resolvedType.displayName ?: @"?"]
                                         at:v.location];
                return YES;
                }
            if (XTTensorIsLiteral(v))
                {
                if (![self tensorAdoptLiteral:v to:de])
                    return YES;
                ve = de;
                }
            }
        t = [self tensorOperand:v as:ve];
        }
    else
        {
        // `t op= v` is `t = t op v`, written in place: `d` reads the
        // destination's own element.
        NSDictionary<NSNumber*, NSString*>* ops = @{
            @(XTAssignOpAdd) : @"+", @(XTAssignOpSub) : @"-", @(XTAssignOpMul) : @"*", @(XTAssignOpDiv) : @"/", @(XTAssignOpMod) : @"%"
        };
        NSString* op = ops[@(node.assignOp)];
        if (!op)
            {
            [self.diagnostics emitError:[NSString stringWithFormat:@"'%@' takes no compound assignment but += -= *= /= and %%=",
                                                                   dt.displayName]
                                     at:node.location];
            return YES;
            }
        XTTensorTree* d = [XTTensorTree new];
        d.sig = @"d";
        d.leaves = [NSMutableArray array];
        d.elem = de;
        d.rank = drank;
        t = [self tensorTreeOp:op left:dest right:v lsig:d at:node.location];
        if (!t)
            return YES;
        }
    if (t.rank > drank)
        {
        [self.diagnostics emitError:[NSString stringWithFormat:@"a value of rank %ld does not fit '%@', of rank %ld", (long)t.rank,
                                                               dt.displayName, (long)drank]
                                 at:node.location];
        return YES;
        }
    // A block-scaled destination encodes any float value (its elements read
    // as f32).
    NSString* dmx = XTTensorMxElem(dt);
    if (dmx ? !XTElemFloat(t.elem) : !XTElemHolds(t.elem, de))
        {
        NSString* vn = t.rank ? [self tensorTypeOf:t.elem rank:t.rank].displayName : XTElemCanon(t.elem);
        NSString* cast = t.rank ? [self tensorTypeOf:de rank:t.rank].displayName : XTElemCanon(de);
        [self.diagnostics emitError:[NSString stringWithFormat:@"'%@' does not hold every value of '%@': cast it, as in (%@)x",
                                                               dt.displayName, vn, cast]
                                 at:node.location];
        return YES;
        }
    NSMutableArray<XTASTNode*>* args = [NSMutableArray arrayWithObject:dest];
    [args addObjectsFromArray:t.leaves];
    XTASTNode* wasNode = self.tensorMxWriteNode;
    self.tensorMxWriteNode = dest;
    [self tensorFinish:node tree:t full:[NSString stringWithFormat:@"set:%@:%ld %@", dmx ?: XTElemCanon(de), (long)drank, t.sig] args:args];
    self.tensorMxWriteNode = wasNode;
    return YES;
    }

- (void)tensorRefuseCondition:(XTASTNode*)cond
    {
    if (XTTensorTypeRank(cond.resolvedType))
        [self.diagnostics emitError:[NSString stringWithFormat:@"'%@' is not a condition: test its elements one at a time",
                                                               cond.resolvedType.displayName]
                                 at:cond.location];
    }

/****************************************************************************\
|* A tensor temporary fused into the statement that reads it.
|*
|* `tensor<E, R> s = X;` and a later statement that reads s, element-wise:
|* the reader gets `(tensor<E, R>)X` in place of each s and the declaration
|* goes, so the two are one tree, one kernel and one pass, and s is never
|* made. Only when optimising (tensorFuse), and only when nothing can tell:
|*   a. s is a local declared alone by its statement, of a tensor type;
|*   b. X is an element-wise tree (operators, unary minus, casts, Math
|*      functions), not a matmul, a call or a conversion into block-scaled
|*      storage;
|*   c. X's leaves and the reader's are names, literals and field reads
|*      (`name.field`, its class having a field of that name and no
|*      zero-argument method of it: never a getter's call);
|*   d. in the reader s is only a whole operand of the tree: a declaration's
|*      or an assignment's value, or the one argument of a method call that
|*      names s (the receiver and the other arguments names, literals or
|*      field reads);
|*   e. nothing after the reader names s;
|*   f. (tensorFuse) not at -O0, where s stays for the debugger;
|*   ii. a statement between the two declares or assigns only names of its
|*      own, calls nothing, and names neither s nor X's leaves.
|* Broadcasting commutes with element-wise operations, so the reader's
|* element at each position is what it was; an operand that shares the
|* destination's storage is the kernel's own case (its `alias`); the cast
|* keeps s's rounding. A shape mismatch among X's operands is then reported
|* at the reader. Applied in order, so a chain (s; t = f(s); d += g(t))
|* fuses whole.
|*
|* #2116 replaces this step: once a tensor statement is a par block at its
|* site, the par-block fuser (#147) joins neighbours and this goes; it also
|* takes the trees of operator methods in, which this does not. As the port.
\****************************************************************************/

// Whether m reads a field (c): `name.field`, name a variable of a class
// that, with its ancestors, has an instance field of that name and no
// zero-argument method of it. Anything else (a getter, a protocol, a
// generic or unknown class) refuses.
static BOOL XTFuseField(XTSemanticAnalyzer* sa, XTMemberAccessNode* m)
    {
    if (m.isArrow || ![m.base isKindOfClass:[XTIdentifierNode class]])
        return NO;
    XTSymbol* sym = [[sa currentScope] lookupSymbol:((XTIdentifierNode*)m.base).identName];
    // `Var* v`: a pointer to the class (one level, no more).
    XTType* t = sym.symbolType;
    if ([t isKindOfClass:[XTPointerType class]])
        t = ((XTPointerType*)t).pointeeType;
    if (!t || t.kind != XTTypeKindClass || [t isKindOfClass:[XTPointerType class]])
        return NO;
    XTClassDeclNode* cls = sa.classesByName[t.displayName];
    if (!cls)
        return NO;
    NSString* owner = nil;
    if ([sa zeroArgMethodNamed:m.memberName inClass:cls ownerClassOut:&owner])
        return NO;
    for (XTClassDeclNode* c = cls; c; c = c.parentClass)
        for (XTVariableDeclNode* iv in c.ivars)
            if ([iv.varName isEqualToString:m.memberName])
                return !iv.isStatic;
    return NO;
    }

// Whether n names `name` anywhere in its tree.
static BOOL XTFuseNames(id n, NSString* name)
    {
    if ([n isKindOfClass:[XTIdentifierNode class]] && [((XTIdentifierNode*)n).identName isEqualToString:name])
        return YES;
    __block BOOL found = NO;
    XTASTEachChild(n, ^(id c) {
      if (!found && XTFuseNames(c, name))
          found = YES;
    });
    return found;
    }

static BOOL XTFuseLiteral(XTASTNode* n)
    {
    return [n isKindOfClass:[XTLiteralIntNode class]] || [n isKindOfClass:[XTLiteralFloatNode class]] ||
           [n isKindOfClass:[XTLiteralBoolNode class]];
    }

// Whether an operand's type can carry a user operator: a class, or a
// pointer to one, that is not a tensor. `m + 1` on a Mut* is a method call,
// which may change anything (#2207).
static BOOL XTFuseObjectOperand(XTSemanticAnalyzer* sa, XTASTNode* n)
    {
    XTType* t = n.resolvedType;
    if (!t && [n isKindOfClass:[XTIdentifierNode class]])
        t = [[sa currentScope] lookupSymbol:((XTIdentifierNode*)n).identName].symbolType;
    if ([t isKindOfClass:[XTPointerType class]])
        t = ((XTPointerType*)t).pointeeType;
    return t && t.kind == XTTypeKindClass && ![t isKindOfClass:[XTPointerType class]] && ![t.displayName hasPrefix:@"__tensor_"];
    }

// Whether n is an element-wise tree over names and literals (c, d): each
// name in *names, and *uses counts `s` among them.
static BOOL XTFuseTree(XTSemanticAnalyzer* sa, XTASTNode* n, NSString* _Nullable s, NSMutableSet<NSString*>* names, NSUInteger* uses)
    {
    if ([n isKindOfClass:[XTIdentifierNode class]])
        {
        NSString* name = ((XTIdentifierNode*)n).identName;
        if (s && [name isEqualToString:s])
            (*uses)++;
        [names addObject:name];
        return YES;
        }
    if (XTFuseLiteral(n))
        return YES;
    if ([n isKindOfClass:[XTMemberAccessNode class]])
        {
        if (!XTFuseField(sa, (XTMemberAccessNode*)n))
            return NO;
        NSString* base = ((XTIdentifierNode*)((XTMemberAccessNode*)n).base).identName;
        if (s && [base isEqualToString:s])
            return NO;
        [names addObject:base];
        return YES;
        }
    if ([n isKindOfClass:[XTBinaryExprNode class]])
        {
        XTBinaryExprNode* b = (XTBinaryExprNode*)n;
        // An operator of a class's own is a call (#2207).
        if (XTFuseObjectOperand(sa, b.left) || XTFuseObjectOperand(sa, b.right))
            return NO;
        switch (b.op)
            {
        case XTBinaryOpAdd: case XTBinaryOpSub: case XTBinaryOpMul: case XTBinaryOpDiv: case XTBinaryOpMod:
        case XTBinaryOpEq: case XTBinaryOpNeq: case XTBinaryOpLt: case XTBinaryOpGt: case XTBinaryOpLe: case XTBinaryOpGe:
            return XTFuseTree(sa, b.left, s, names, uses) && XTFuseTree(sa, b.right, s, names, uses);
        default:
            return NO;
            }
        }
    if ([n isKindOfClass:[XTUnaryExprNode class]])
        return ((XTUnaryExprNode*)n).op == XTUnaryOpNeg && !XTFuseObjectOperand(sa, ((XTUnaryExprNode*)n).operand)
               && XTFuseTree(sa, ((XTUnaryExprNode*)n).operand, s, names, uses);
    if ([n isKindOfClass:[XTCastExprNode class]])
        return XTFuseTree(sa, ((XTCastExprNode*)n).operand, s, names, uses);
    if ([n isKindOfClass:[XTMethodCallExprNode class]])
        {
        XTMethodCallExprNode* m = (XTMethodCallExprNode*)n;
        if (![m.receiver isKindOfClass:[XTIdentifierNode class]] ||
            ![((XTIdentifierNode*)m.receiver).identName isEqualToString:@"Math"] || m.arguments.count == 0)
            return NO;
        for (XTASTNode* a in m.arguments)
            if (!XTFuseTree(sa, a, s, names, uses))
                return NO;
        return YES;
        }
    return NO;
    }

// Whether a reader's assignment target calls nothing (#2207): a name, a
// field read (never a getter), or a subscript of such a target whose indices,
// ranges and slices are trees of names, literals and field reads, with no
// index operator of a class's own. `dest().t = s` ran dest() after the
// fused expression's operands were read, where the temporary had been made
// before it. Its names go into *names.
static BOOL XTFuseTarget(XTSemanticAnalyzer* sa, XTASTNode* _Nullable n, NSMutableSet<NSString*>* names)
    {
    if (!n)
        return YES;
    if ([n isKindOfClass:[XTIdentifierNode class]] || [n isKindOfClass:[XTMemberAccessNode class]])
        {
        NSUInteger none = 0;
        return XTFuseTree(sa, n, nil, names, &none);
        }
    if ([n isKindOfClass:[XTSubscriptExprNode class]])
        {
        XTSubscriptExprNode* sub = (XTSubscriptExprNode*)n;
        // A class's own index operator is a call; a tensor's element is not.
        if (XTFuseObjectOperand(sa, sub.base) || !XTFuseTarget(sa, sub.base, names) || !XTFuseTarget(sa, sub.index, names))
            return NO;
        for (XTASTNode* e in sub.extraIndices)
            if (!XTFuseTarget(sa, e, names))
                return NO;
        return YES;
        }
    if ([n isKindOfClass:[XTRangeExprNode class]] || [n isKindOfClass:[XTSliceExprNode class]])
        {
        __block BOOL ok = YES;
        XTASTEachChild(n, ^(id c) {
          if (ok && !XTFuseTarget(sa, c, names))
              ok = NO;
        });
        return ok;
        }
    NSUInteger none = 0;
    return XTFuseTree(sa, n, nil, names, &none);
    }

// Whether st may stand between the temporary and its reader (ii): a
// declaration, or an assignment to a name declared since the temporary,
// calling nothing and naming neither s nor X's leaves. Its own names go
// into *own.
static BOOL XTFuseBetween(XTSemanticAnalyzer* sa, XTASTNode* st, NSString* s, NSSet<NSString*>* leaves, NSMutableSet<NSString*>* own)
    {
    XTASTNode* e = nil;
    if ([st isKindOfClass:[XTVariableDeclNode class]])
        {
        XTVariableDeclNode* d = (XTVariableDeclNode*)st;
        if (d.constructorArgs.count > 0 || d.isStatic)
            return NO;
        [own addObject:d.varName];
        e = d.initialiser;
        }
    else if ([st isKindOfClass:[XTExpressionStatementNode class]])
        {
        XTASTNode* x = ((XTExpressionStatementNode*)st).expression;
        if (![x isKindOfClass:[XTAssignExprNode class]] || ![((XTAssignExprNode*)x).lhs isKindOfClass:[XTIdentifierNode class]] ||
            ![own containsObject:((XTIdentifierNode*)((XTAssignExprNode*)x).lhs).identName])
            return NO;
        e = ((XTAssignExprNode*)x).rhs;
        }
    else
        return NO;
    if (!e)
        return YES;
    NSMutableSet<NSString*>* names = [NSMutableSet set];
    NSUInteger uses = 0;
    if (!XTFuseTree(sa, e, nil, names, &uses))
        return NO;
    if ([names containsObject:s] || [names intersectsSet:leaves])
        return NO;
    return YES;
    }

// The reader of s (d): a declaration or an assignment (plain, compound, or
// into a view) whose value is an element-wise tree reading s, its target
// not naming s; or a method call one of whose arguments is such a tree, the
// receiver and the other arguments names, literals and field reads. Whether
// it is.
static BOOL XTFuseReader(XTSemanticAnalyzer* sa, XTASTNode* st, NSString* s)
    {
    NSMutableSet<NSString*>* names = [NSMutableSet set];
    NSUInteger uses = 0;
    if ([st isKindOfClass:[XTVariableDeclNode class]])
        {
        XTVariableDeclNode* d = (XTVariableDeclNode*)st;
        if (d.constructorArgs.count > 0 || d.isStatic || !d.initialiser || [d.varName isEqualToString:s])
            return NO;
        return XTFuseTree(sa, d.initialiser, s, names, &uses) && uses > 0;
        }
    if (![st isKindOfClass:[XTExpressionStatementNode class]])
        return NO;
    XTASTNode* x = ((XTExpressionStatementNode*)st).expression;
    if ([x isKindOfClass:[XTMethodCallExprNode class]])
        {
        XTMethodCallExprNode* m = (XTMethodCallExprNode*)x;
        NSMutableSet<NSString*>* other = [NSMutableSet set];
        NSUInteger none = 0;
        if (![m.receiver isKindOfClass:[XTIdentifierNode class]] && ![m.receiver isKindOfClass:[XTMemberAccessNode class]])
            return NO;
        if (!XTFuseTree(sa, m.receiver, nil, other, &none) || [other containsObject:s])
            return NO;
        NSUInteger readers = 0;
        for (XTASTNode* arg in m.arguments)
            {
            if (XTFuseNames(arg, s))
                {
                readers++;
                if (!XTFuseTree(sa, arg, s, names, &uses) || uses == 0)
                    return NO;
                }
            else if (!([arg isKindOfClass:[XTIdentifierNode class]] || XTFuseLiteral(arg) ||
                       ([arg isKindOfClass:[XTMemberAccessNode class]] && XTFuseField(sa, (XTMemberAccessNode*)arg))))
                return NO;
            }
        return readers == 1;
        }
    if (![x isKindOfClass:[XTAssignExprNode class]])
        return NO;
    XTAssignExprNode* a = (XTAssignExprNode*)x;
    switch (a.assignOp)
        {
    case XTAssignOpAssign: case XTAssignOpAdd: case XTAssignOpSub: case XTAssignOpMul: case XTAssignOpDiv: case XTAssignOpMod:
        break;
    default:
        return NO;
        }
    if (XTFuseNames(a.lhs, s))
        return NO;
    NSMutableSet<NSString*>* targetNames = [NSMutableSet set];
    if (!XTFuseTarget(sa, a.lhs, targetNames))
        return NO;
    return XTFuseTree(sa, a.rhs, s, names, &uses) && uses > 0;
    }

// Each name s under n (not n itself) replaced by its own copy of `with`.
static void XTFuseReplace(XTASTNode* n, NSString* s, XTASTNode* with)
    {
    NSMutableArray* kids = [NSMutableArray array];
    XTASTEachChild(n, ^(id c) {
      [kids addObject:c];
    });
    for (XTASTNode* c in kids)
        {
        if ([c isKindOfClass:[XTIdentifierNode class]] && [((XTIdentifierNode*)c).identName isEqualToString:s])
            XTASTReplace(n, c, XTASTDeepCopy(with));
        else
            XTFuseReplace(c, s, with);
        }
    }

- (void)tensorAnalyzeBlock:(XTBlockNode*)block
    {
    NSArray<XTASTNode*>* sts = block.statements;
    for (NSUInteger i = 0; i < sts.count; i++)
        {
        XTASTNode* st = sts[i];
        // a: `tensor<E, R> s = X;`, X copied before it is analysed.
        XTVariableDeclNode* d = nil;
        XTASTNode* x = nil;
        if (self.tensorFuse && !block.isDeclList && [st isKindOfClass:[XTVariableDeclNode class]])
            {
            d = (XTVariableDeclNode*)st;
            if (d.initialiser && d.constructorArgs.count == 0 && !d.isStatic && !d.isGlobal && d.declaredType &&
                XTTensorTypeRank(d.declaredType) > 0)
                x = XTASTDeepCopy(d.initialiser);
            }
        [self analyzeNode:st];
        [self tensorNoteRegion:st];
        if (!x)
            continue;
        // b, c: X an element-wise tree of names and literals.
        XTTensorTree* t = [self tensorTreeOf:d.initialiser];
        NSMutableSet<NSString*>* leaves = [NSMutableSet set];
        NSUInteger uses = 0;
        if (!t || t.mxRoot || !XTFuseTree(self, x, nil, leaves, &uses))
            continue;
        // ii, then the reader (d), then nothing after it names s (e).
        NSString* s = d.varName;
        NSMutableSet<NSString*>* own = [NSMutableSet set];
        NSUInteger j = i + 1;
        while (j < sts.count && !XTFuseNames(sts[j], s) && XTFuseBetween(self, sts[j], s, leaves, own))
            j++;
        if (j >= sts.count || !XTFuseReader(self, sts[j], s))
            continue;
        BOOL later = NO;
        for (NSUInteger k = j + 1; k < sts.count && !later; k++)
            later = XTFuseNames(sts[k], s);
        if (later)
            continue;
        XTCastExprNode* as = [[XTCastExprNode alloc] initWithType:d.declaredType operand:x location:d.initialiser.location];
        XTFuseReplace(sts[j], s, as);
        // The declaration goes, and its kernel is no longer asked for.
        XTBlockNode* gone = [[XTBlockNode alloc] initWithStatements:@[] location:st.location];
        gone.isDeclList = YES;
        XTASTReplace(block, st, gone);
        if (!self.tensorAbsorbed)
            self.tensorAbsorbed = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality |
                                                                    NSPointerFunctionsStrongMemory];
        [self.tensorAbsorbed addObject:d.initialiser];
        sts = block.statements;
        }
    }

/****************************************************************************\
|* A statement whose value is one element-wise tensor tree with a kernel of
|* its own (#2116): `tensor<E, R> s = X;`, `d = X;` or `d op= X;`, when
|* optimising. The next parse may write it at its site as a region, a par
|* block the fuser can join with its neighbours, falling back to the kernel.
|* Not a block-scaled or f4 tree (their kernels stay as they are), nor one
|* absorbed into its reader. The site is the statement's start.
\****************************************************************************/
- (void)tensorNoteRegion:(XTASTNode*)st
    {
    if (!self.tensorFuse)
        return;
    XTASTNode* v = nil;
    if ([st isKindOfClass:[XTVariableDeclNode class]])
        v = ((XTVariableDeclNode*)st).initialiser;
    else if ([st isKindOfClass:[XTExpressionStatementNode class]])
        v = ((XTExpressionStatementNode*)st).expression;
    if (!v)
        return;
    XTTensorTree* t = [self.tensorTrees objectForKey:v];
    if (!t && [v isKindOfClass:[XTAssignExprNode class]] && ((XTAssignExprNode*)v).assignOp == XTAssignOpAssign)
        {
        v = ((XTAssignExprNode*)v).rhs;
        t = [self.tensorTrees objectForKey:v];
        }
    if (!t || !t.full || t.mxRoot || [self.tensorAbsorbed containsObject:v])
        return;
    // A packed element type (`f8$e5m2`) is left to its kernel too: its
    // spelling is a parameter's, not a local's.
    if ([t.full rangeOfString:@"$"].location != NSNotFound || [t.full rangeOfString:@":f4:"].location != NSNotFound ||
        !([t.full hasPrefix:@"new "] || [t.full hasPrefix:@"set:"]))
        return;
    if (!self.tensorRegions)
        self.tensorRegions = [NSMutableArray array];
    XTSourceLocation* at = st.location;
    [self.tensorRegions addObject:@[ v, [NSString stringWithFormat:@"%@\t%lu\t%lu\t%@", at.filename ?: @"", (unsigned long)at.line,
                                                                    (unsigned long)at.column, t.full] ]];
    }

- (void)tensorNoteBody:(nullable XTASTNode*)body
    {
    if (body && ![body isKindOfClass:[XTBlockNode class]])
        [self tensorNoteRegion:body];
    }

- (NSArray<NSString*>*)tensorRegionRequests
    {
    // A temporary later absorbed into its reader (#2130) is not one.
    NSMutableArray<NSString*>* out = [NSMutableArray array];
    for (NSArray* r in self.tensorRegions)
        if (![self.tensorAbsorbed containsObject:r[0]])
            [out addObject:r[1]];
    return out;
    }

- (NSArray<NSString*>*)tensorKernelRequests
    {
    NSMutableSet<NSString*>* out = [NSMutableSet set];
    for (XTASTNode* n in self.tensorTrees)
        if (![self.tensorAbsorbed containsObject:n])
            {
            XTTensorTree* t = [self.tensorTrees objectForKey:n];
            if (t.full)
                [out addObject:t.full];
            }
    if (self.tensorMatmuls)
        [out unionSet:self.tensorMatmuls];
    return [out.allObjects sortedArrayUsingSelector:@selector(compare:)];
    }

@end
