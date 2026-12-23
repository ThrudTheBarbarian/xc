/****************************************************************************\
|* XTSemanticAnalyzer+Secret.m
|*
|* The compile-time rules of `secret:` (#1605, part 4). A pass over the
|* analysed tree, after everything else sema does, with its own scopes:
|*
|*   * an expression is SECRET when it reads a `secret:` declaration (local,
|*     parameter, global, or a field of an object), calls a function or method
|*     whose result is `secret:`, calls a method that returns a value on a
|*     secret receiver, or is computed from a secret operand;
|*   * a local given a secret value — its initialiser, an assignment, a tuple
|*     target, a for-in variable over a secret collection — is TAINTED for the
|*     rest of its scope, so `u32 b = key[0]; printf("%u", b);` is caught;
|*   * `declassify(e)` is never secret;
|*   * a secret argument to a formatter (a variadic printf, printfAt,
|*     withFormat, appendFormat, error, warning or info, or a variadic
|*     function or method that forwards its `...`) is an ERROR. appendFormat
|*     on a secret receiver is allowed: the text stays secret.
|*
|* Taint is monotonic and follows the walk order (a loop is walked once).
|* The self-hosted compiler has the same pass (Sema.xc, checkSecrets), and the
|* two must report the same diagnostics at the same places.
\****************************************************************************/

#import "XTSemanticAnalyzer+Private.h"
#import "XTPointerType.h"
#import "XTStructType.h"

@interface XTSecretCheck : NSObject
@property(nonatomic, weak) XTSemanticAnalyzer* analyzer;
@property(nonatomic) NSMutableDictionary<NSString*, NSNumber*>* decls;   // mangled -> flags
@property(nonatomic) NSMutableSet<NSString*>* fields;                    // "Class.field", secret
@property(nonatomic) NSMutableDictionary<NSString*, NSString*>* parents; // class -> parent
@property(nonatomic) NSMutableSet<NSString*>* globals;                   // secret globals
@property(nonatomic) NSMutableArray<NSMutableDictionary<NSString*, NSNumber*>*>* scopes;
@property(nonatomic, nullable) NSString* currentClass;
@end

enum
    {
    XTSecDeclSecretResult = 1,
    XTSecDeclVarargs = 2,
    XTSecDeclForwards = 4,
    };

@implementation XTSecretCheck

- (void)collect:(XTProgramNode*)program
    {
    for (XTASTNode* d in program.declarations)
        {
        if ([d isKindOfClass:[XTFunctionDeclNode class]])
            {
            XTFunctionDeclNode* f = (XTFunctionDeclNode*)d;
            if (f.mangledName)
                self.decls[f.mangledName] = @((f.isSecretResult ? XTSecDeclSecretResult : 0) |
                                              (f.isVarArgs ? XTSecDeclVarargs : 0) |
                                              (f.forwardsVarargs ? XTSecDeclForwards : 0));
            }
        else if ([d isKindOfClass:[XTVariableDeclNode class]])
            {
            XTVariableDeclNode* v = (XTVariableDeclNode*)d;
            if (v.isSecret && v.varName)
                [self.globals addObject:v.varName];
            }
        else if ([d isKindOfClass:[XTClassDeclNode class]])
            {
            XTClassDeclNode* c = (XTClassDeclNode*)d;
            if (!c.className)
                continue;
            if (c.parentName)
                self.parents[c.className] = c.parentName;
            for (XTVariableDeclNode* iv in c.ivars)
                if (iv.isSecret && iv.varName)
                    [self.fields addObject:[NSString stringWithFormat:@"%@.%@", c.className, iv.varName]];
            for (XTMethodDeclNode* m in c.methods)
                if (m.mangledName)
                    self.decls[m.mangledName] = @((m.isSecretResult ? XTSecDeclSecretResult : 0) |
                                                  (m.isVarArgs ? XTSecDeclVarargs : 0) |
                                                  (m.forwardsVarargs ? XTSecDeclForwards : 0));
            }
        }
    }

// ── Names ────────────────────────────────────────────────────────────────
- (void)define:(NSString*)name secret:(BOOL)secret
    {
    if (name && self.scopes.count > 0)
        self.scopes.lastObject[name] = @(secret);
    }

- (nullable NSMutableDictionary*)scopeHolding:(NSString*)name
    {
    for (NSInteger i = (NSInteger)self.scopes.count - 1; i >= 0; i--)
        if (self.scopes[(NSUInteger)i][name])
            return self.scopes[(NSUInteger)i];
    return nil;
    }

// A secret field of `cls` or of a class it inherits from.
- (BOOL)fieldIsSecret:(NSString*)field inClass:(nullable NSString*)cls
    {
    NSUInteger guard = 0;
    while (cls && guard++ < 64)
        {
        if ([self.fields containsObject:[NSString stringWithFormat:@"%@.%@", cls, field]])
            return YES;
        cls = self.parents[cls];
        }
    return NO;
    }

- (BOOL)nameIsSecret:(NSString*)name
    {
    NSMutableDictionary* sc = [self scopeHolding:name];
    if (sc)
        return [sc[name] boolValue];
    if ([self fieldIsSecret:name inClass:self.currentClass])
        return YES;
    return [self.globals containsObject:name];
    }

// The class an expression's value is an object (or a pointer to one) of.
static NSString* _Nullable XTSecClassOf(XTType* _Nullable t)
    {
    if ([t isKindOfClass:[XTPointerType class]])
        t = ((XTPointerType*)t).pointeeType;
    return t.kind == XTTypeKindClass ? t.displayName : nil;
    }

// ── Expressions ──────────────────────────────────────────────────────────
// The operands as written: an operator's rewrite is not one of them.
- (NSArray<XTASTNode*>*)operandsOf:(XTASTNode*)e
    {
    NSMutableArray* k = [NSMutableArray array];
#define XTSEC_ADD(x)          \
    do                        \
        {                     \
        XTASTNode* _n = (x);  \
        if (_n)               \
            [k addObject:_n]; \
        } while (0)
    if ([e isKindOfClass:[XTBinaryExprNode class]])
        {
        XTSEC_ADD(((XTBinaryExprNode*)e).left);
        XTSEC_ADD(((XTBinaryExprNode*)e).right);
        }
    else if ([e isKindOfClass:[XTUnaryExprNode class]])
        XTSEC_ADD(((XTUnaryExprNode*)e).operand);
    else if ([e isKindOfClass:[XTPostfixExprNode class]])
        XTSEC_ADD(((XTPostfixExprNode*)e).operand);
    else if ([e isKindOfClass:[XTCastExprNode class]])
        XTSEC_ADD(((XTCastExprNode*)e).operand);
    else if ([e isKindOfClass:[XTTernaryExprNode class]])
        {
        XTSEC_ADD(((XTTernaryExprNode*)e).condition);
        XTSEC_ADD(((XTTernaryExprNode*)e).thenExpr);
        XTSEC_ADD(((XTTernaryExprNode*)e).elseExpr);
        }
    else if ([e isKindOfClass:[XTSubscriptExprNode class]])
        {
        XTSubscriptExprNode* s = (XTSubscriptExprNode*)e;
        XTSEC_ADD(s.base);
        XTSEC_ADD(s.index);
        for (XTASTNode* x in s.extraIndices)
            XTSEC_ADD(x);
        }
    else if ([e isKindOfClass:[XTSliceExprNode class]])
        {
        XTSEC_ADD(((XTSliceExprNode*)e).base);
        XTSEC_ADD(((XTSliceExprNode*)e).startExpr);
        XTSEC_ADD(((XTSliceExprNode*)e).endExpr);
        }
    else if ([e isKindOfClass:[XTRangeExprNode class]])
        {
        XTSEC_ADD(((XTRangeExprNode*)e).startExpr);
        XTSEC_ADD(((XTRangeExprNode*)e).endExpr);
        }
    else if ([e isKindOfClass:[XTMemberAccessNode class]])
        XTSEC_ADD(((XTMemberAccessNode*)e).base);
    else if ([e isKindOfClass:[XTAssignExprNode class]])
        {
        XTSEC_ADD(((XTAssignExprNode*)e).lhs);
        XTSEC_ADD(((XTAssignExprNode*)e).rhs);
        }
    else if ([e isKindOfClass:[XTCallExprNode class]])
        {
        for (XTASTNode* a in ((XTCallExprNode*)e).arguments)
            XTSEC_ADD(a);
        XTSEC_ADD(((XTCallExprNode*)e).calleeExpr);
        }
    else if ([e isKindOfClass:[XTMethodCallExprNode class]])
        {
        XTSEC_ADD(((XTMethodCallExprNode*)e).receiver);
        for (XTASTNode* a in ((XTMethodCallExprNode*)e).arguments)
            XTSEC_ADD(a);
        }
    else if ([e isKindOfClass:[XTNewExprNode class]])
        {
        for (XTASTNode* a in ((XTNewExprNode*)e).arguments)
            XTSEC_ADD(a);
        XTSEC_ADD(((XTNewExprNode*)e).countExpr);
        }
#undef XTSEC_ADD
    return k;
    }

- (BOOL)isSecret:(nullable XTASTNode*)e
    {
    if (!e)
        return NO;
    if ([e isKindOfClass:[XTIdentifierNode class]])
        return [self nameIsSecret:((XTIdentifierNode*)e).identName];
    if ([e isKindOfClass:[XTMemberAccessNode class]])
        {
        XTMemberAccessNode* m = (XTMemberAccessNode*)e;
        return [self isSecret:m.base] || [self fieldIsSecret:m.memberName inClass:XTSecClassOf(m.base.resolvedType)];
        }
    if ([e isKindOfClass:[XTCallExprNode class]])
        {
        XTCallExprNode* c = (XTCallExprNode*)e;
        if ([c.resolvedMangledName isEqualToString:@"__intrinsic_declassify"])
            return NO;
        return c.resolvedMangledName && ([self.decls[c.resolvedMangledName] integerValue] & XTSecDeclSecretResult);
        }
    if ([e isKindOfClass:[XTMethodCallExprNode class]])
        {
        XTMethodCallExprNode* c = (XTMethodCallExprNode*)e;
        if (c.resolvedMangledName && ([self.decls[c.resolvedMangledName] integerValue] & XTSecDeclSecretResult))
            return YES;
        return e.resolvedType && e.resolvedType.kind != XTTypeKindVoid && [self isSecret:c.receiver];
        }
    if ([e isKindOfClass:[XTAssignExprNode class]])
        return [self isSecret:((XTAssignExprNode*)e).rhs];
    if ([e isKindOfClass:[XTNewExprNode class]] || [e isKindOfClass:[XTSizeofExprNode class]])
        return NO;
    for (XTASTNode* k in [self operandsOf:e])
        if ([self isSecret:k])
            return YES;
    return NO;
    }

// A local given a secret value stays secret for the rest of its scope.
- (void)taint:(XTASTNode*)target
    {
    if (![target isKindOfClass:[XTIdentifierNode class]])
        return;
    NSString* name = ((XTIdentifierNode*)target).identName;
    NSMutableDictionary* sc = [self scopeHolding:name];
    if (sc)
        sc[name] = @YES;
    }

static BOOL XTSecIsFormatterName(NSString* n)
    {
    return [n isEqualToString:@"printf"] || [n isEqualToString:@"printfAt"] ||
           [n isEqualToString:@"withFormat"] || [n isEqualToString:@"appendFormat"] ||
           [n isEqualToString:@"error"] || [n isEqualToString:@"warning"] ||
           [n isEqualToString:@"info"];
    }

- (void)checkFormatter:(NSString*)name
               mangled:(nullable NSString*)mangled
                  args:(NSArray<XTASTNode*>*)args
    {
    if (!mangled || !name)
        return;
    NSInteger f = [self.decls[mangled] integerValue];
    if (!(f & XTSecDeclVarargs) || !(XTSecIsFormatterName(name) || (f & XTSecDeclForwards)))
        return;
    for (NSUInteger i = 0; i < args.count; i++)
        if ([self isSecret:args[i]])
            [self.analyzer.diagnostics
                emitError:[NSString stringWithFormat:@"a secret value is formatted (argument %lu of '%@'); "
                                                     @"write declassify(...) around it if it is meant to be seen",
                                                     (unsigned long)(i + 1), name]
                       at:args[i].location];
    }

// ── The walk ─────────────────────────────────────────────────────────────
- (void)scanAll:(nullable NSArray<XTASTNode*>*)list
    {
    for (XTASTNode* n in list)
        [self scan:n];
    }

- (void)push
    {
    [self.scopes addObject:[NSMutableDictionary dictionary]];
    }

- (void)pop
    {
    [self.scopes removeLastObject];
    }

- (void)scan:(nullable XTASTNode*)n
    {
    if (!n || [n isKindOfClass:[XTSizeofExprNode class]] || [n isKindOfClass:[XTAsmBlockNode class]])
        return;
    if ([n isKindOfClass:[XTBlockNode class]])
        {
        [self push];
        [self scanAll:((XTBlockNode*)n).statements];
        [self pop];
        return;
        }
    if ([n isKindOfClass:[XTVariableDeclNode class]])
        {
        XTVariableDeclNode* v = (XTVariableDeclNode*)n;
        [self scan:v.initialiser];
        [self scanAll:v.constructorArgs];
        BOOL s = v.isSecret || [self isSecret:v.initialiser];
        for (XTASTNode* a in v.constructorArgs)
            s = s || [self isSecret:a];
        [self define:v.varName secret:s];
        return;
        }
    if ([n isKindOfClass:[XTExpressionStatementNode class]])
        {
        [self scan:((XTExpressionStatementNode*)n).expression];
        return;
        }
    if ([n isKindOfClass:[XTIfNode class]])
        {
        XTIfNode* i = (XTIfNode*)n;
        [self scan:i.condition];
        [self scan:i.thenBlock];
        [self scan:i.elseBlock];
        return;
        }
    if ([n isKindOfClass:[XTWhileNode class]])
        {
        [self scan:((XTWhileNode*)n).condition];
        [self scan:((XTWhileNode*)n).body];
        return;
        }
    if ([n isKindOfClass:[XTForCStyleNode class]])
        {
        XTForCStyleNode* f = (XTForCStyleNode*)n;
        [self push];
        [self scan:f.loopInit];
        [self scan:f.condition];
        [self scan:f.increment];
        [self scan:f.body];
        [self pop];
        return;
        }
    if ([n isKindOfClass:[XTForInNode class]])
        {
        XTForInNode* f = (XTForInNode*)n;
        [self scan:f.collection];
        [self push];
        NSString* var = [f.loopVar isKindOfClass:[XTVariableDeclNode class]] ? ((XTVariableDeclNode*)f.loopVar).varName
                        : [f.loopVar isKindOfClass:[XTIdentifierNode class]] ? ((XTIdentifierNode*)f.loopVar).identName
                                                                              : nil;
        [self define:var secret:[self isSecret:f.collection]];
        [self scan:f.body];
        [self pop];
        return;
        }
    if ([n isKindOfClass:[XTSwitchNode class]])
        {
        XTSwitchNode* s = (XTSwitchNode*)n;
        [self scan:s.subject];
        for (XTSwitchCase* c in s.cases)
            {
            [self push];
            [self scanAll:c.body];
            [self pop];
            }
        return;
        }
    if ([n isKindOfClass:[XTTryNode class]])
        {
        XTTryNode* t = (XTTryNode*)n;
        [self scan:t.tryBlock];
        for (XTCatchClause* c in t.catchClauses)
            {
            [self push];
            [self define:c.varName secret:NO];
            [self scan:c.block];
            [self pop];
            }
        return;
        }
    if ([n isKindOfClass:[XTReturnNode class]])
        {
        [self scanAll:((XTReturnNode*)n).values];
        return;
        }
    if ([n isKindOfClass:[XTDeferNode class]])
        {
        [self scan:((XTDeferNode*)n).body];
        return;
        }
    if ([n isKindOfClass:[XTThrowNode class]])
        {
        [self scan:((XTThrowNode*)n).operand];
        return;
        }
    if ([n isKindOfClass:[XTDeleteNode class]])
        {
        [self scan:((XTDeleteNode*)n).operand];
        return;
        }
    if ([n isKindOfClass:[XTTupleAssignNode class]])
        {
        XTTupleAssignNode* t = (XTTupleAssignNode*)n;
        for (XTASTNode* x in t.targets)
            if (![x isKindOfClass:[XTVariableDeclNode class]])
                [self scan:x];
        [self scan:t.sourceExpr];
        BOOL s = [self isSecret:t.sourceExpr];
        for (XTASTNode* x in t.targets)
            {
            if ([x isKindOfClass:[XTVariableDeclNode class]])
                [self define:((XTVariableDeclNode*)x).varName secret:s || ((XTVariableDeclNode*)x).isSecret];
            else if (s)
                [self taint:x];
            }
        return;
        }
    // An expression: its operands first, then what it does.
    [self scanAll:[self operandsOf:n]];
    if ([n isKindOfClass:[XTAssignExprNode class]])
        {
        XTAssignExprNode* a = (XTAssignExprNode*)n;
        if ([self isSecret:a.rhs])
            [self taint:a.lhs];
        }
    else if ([n isKindOfClass:[XTCallExprNode class]])
        {
        XTCallExprNode* c = (XTCallExprNode*)n;
        [self checkFormatter:c.calleeName mangled:c.resolvedMangledName args:c.arguments];
        }
    else if ([n isKindOfClass:[XTMethodCallExprNode class]])
        {
        XTMethodCallExprNode* c = (XTMethodCallExprNode*)n;
        if (!([c.methodName isEqualToString:@"appendFormat"] && [self isSecret:c.receiver]))
            [self checkFormatter:c.methodName mangled:c.resolvedMangledName args:c.arguments];
        }
    }

- (void)body:(nullable XTASTNode*)body params:(NSArray<XTParamNode*>*)params
    {
    if (!body)
        return;
    [self push];
    for (XTParamNode* p in params)
        [self define:p.paramName secret:p.isSecret];
    [self scan:body];
    [self pop];
    }

- (void)run:(XTProgramNode*)program
    {
    [self collect:program];
    for (XTASTNode* d in program.declarations)
        {
        if ([d isKindOfClass:[XTFunctionDeclNode class]])
            {
            self.currentClass = nil;
            [self body:((XTFunctionDeclNode*)d).body params:((XTFunctionDeclNode*)d).parameters];
            }
        else if ([d isKindOfClass:[XTClassDeclNode class]])
            {
            XTClassDeclNode* c = (XTClassDeclNode*)d;
            self.currentClass = c.className;
            for (XTMethodDeclNode* m in c.methods)
                [self body:m.body params:m.parameters];
            self.currentClass = nil;
            }
        }
    }

@end

@implementation XTSemanticAnalyzer (Secret)

- (void)checkSecrets:(XTProgramNode*)program
    {
    XTSecretCheck* c = [[XTSecretCheck alloc] init];
    c.analyzer = self;
    c.decls = [NSMutableDictionary dictionary];
    c.fields = [NSMutableSet set];
    c.parents = [NSMutableDictionary dictionary];
    c.globals = [NSMutableSet set];
    c.scopes = [NSMutableArray array];
    [c run:program];
    }

@end
