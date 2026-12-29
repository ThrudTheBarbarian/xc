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
|*     on a secret receiver is allowed: the text stays secret;
|*   * a secret NUMBER (an integer, enum, bool or float: a value, not a
|*     reference) copied where it is not secret is a -Wsecret-copy warning:
|*     into a local, field or global not declared `secret:`, an element of an
|*     array that is not, a parameter that is not, or out of a function whose
|*     result is not. The local is tainted all the same;
|*   * outside a `:constantTime` function, a secret condition (if, while,
|*     for, ?:, switch), array index or divisor is a -Wsecret-timing warning:
|*     its timing can reveal the secret;
|*   * a secret passed to a C function (a declaration with no body that is no
|*     xc library's, or one declared `extern`) where its parameter is not
|*     `secret:` is a -Wsecret-copy warning whatever its type: C reads through
|*     a pointer as freely as it copies a number, and wipes nothing; the same
|*     for an argument in a C function's variadic tail (a formatter's is the
|*     error above). `secret:` on a C function's result is a warning at its
|*     declaration: the value is secret here, but C code made it and keeps
|*     what copies it made;
|*   * a par block that holds a secret (a capture given a secret value, or a
|*     `secret:` local in its body) is marked parHoldsSecret: it has no GPU
|*     form (XTIRParCheck), and `:device(gpu)`, `gpus` or `all` on it is an
|*     error.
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
@property(nonatomic) NSMutableDictionary<NSString*, NSNumber*>* decls;   // function: mangled, method: "Class.mangled" -> flags
@property(nonatomic) NSMutableSet<NSString*>* classNames;               // every class
@property(nonatomic) NSMutableSet<NSString*>* fields;                    // "Class.field", secret
@property(nonatomic) NSMutableDictionary<NSString*, NSString*>* parents; // class -> parent
@property(nonatomic) NSMutableSet<NSString*>* globals;                   // secret globals
@property(nonatomic) NSMutableSet<NSString*>* captures;                  // par block / block literal classes
@property(nonatomic) NSMutableDictionary<NSString*, XTClassDeclNode*>* parBlocks; // name -> its par block class
@property(nonatomic) NSMutableArray<XTClassDeclNode*>* parOrder;                // the par block classes, in order
@property(nonatomic) NSMutableDictionary<NSString*, XTClassDeclNode*>* blkImpls;  // a block literal's class, by name
@property(nonatomic) NSMutableArray<NSMutableDictionary<NSString*, NSNumber*>*>* scopes;
@property(nonatomic) NSMutableDictionary<NSString*, NSArray<NSNumber*>*>* params; // as decls -> secret per param
@property(nonatomic, nullable) NSString* currentClass;
@property(nonatomic, nullable) NSString* currentFunction; // its name, while its body is walked
@property(nonatomic) BOOL currentSecretResult;
@property(nonatomic) BOOL currentConstantTime;
@end

// A scope's value for a name: declared `secret:`, tainted, or neither.
enum
    {
    XTSecPlain = 0,
    XTSecTainted = 1,
    XTSecDeclared = 2,
    };

enum
    {
    XTSecDeclSecretResult = 1,
    XTSecDeclVarargs = 2,
    XTSecDeclForwards = 4,
    XTSecDeclCCallee = 8,
    };

@implementation XTSecretCheck

static NSArray<NSNumber*>* XTSecParamFlags(NSArray<XTParamNode*>* ps)
    {
    NSMutableArray* a = [NSMutableArray array];
    for (XTParamNode* p in ps)
        [a addObject:@(p.isSecret)];
    return a;
    }

// A C function: a declaration with no body that is no xc library's (one read
// from an interface has its body in the library, unless it was declared
// `extern` there), or one imported from C. As the port's secIsCCallee.
static BOOL XTSecIsCCallee(XTFunctionDeclNode* f)
    {
    if (f.isCImport)
        return YES;
    return f.body == nil && (!f.isInterfaceImport || f.isExtern);
    }

- (void)collect:(XTProgramNode*)program
    {
    for (XTASTNode* d in program.declarations)
        {
        if ([d isKindOfClass:[XTFunctionDeclNode class]])
            {
            XTFunctionDeclNode* f = (XTFunctionDeclNode*)d;
            BOOL c = XTSecIsCCallee(f);
            if (f.mangledName)
                {
                self.decls[f.mangledName] = @((f.isSecretResult ? XTSecDeclSecretResult : 0) |
                                              (f.isVarArgs ? XTSecDeclVarargs : 0) |
                                              (f.forwardsVarargs ? XTSecDeclForwards : 0) |
                                              (c ? XTSecDeclCCallee : 0));
                self.params[f.mangledName] = XTSecParamFlags(f.parameters);
                }
            if (c && f.isSecretResult && f.funcName)
                [self.analyzer.diagnostics
                    emitWarning:[NSString stringWithFormat:@"'%@' is a C function whose result is declared secret:; "
                                                           @"it is secret here, but the C code that made it does not "
                                                           @"wipe the copies it made",
                                                           f.funcName]
                       category:XTWarnSecretCopy
                             at:f.location];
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
            [self.classNames addObject:c.className];
            if (c.parentName)
                self.parents[c.className] = c.parentName;
            if (c.isParBlock || [c.className hasPrefix:@"BlkImpl$"])
                [self.captures addObject:c.className];
            if ([c.className hasPrefix:@"BlkImpl$"])
                self.blkImpls[c.className] = c;
            if (c.isParBlock)
                {
                self.parBlocks[c.className] = c;
                [self.parOrder addObject:c];
                }
            for (XTVariableDeclNode* iv in c.ivars)
                if (iv.isSecret && iv.varName)
                    [self.fields addObject:[NSString stringWithFormat:@"%@.%@", c.className, iv.varName]];
            // A method under its class's name: two classes' methods of one
            // name are different methods (#1937).
            for (XTMethodDeclNode* m in c.methods)
                if (m.mangledName)
                    {
                    NSString* key = [NSString stringWithFormat:@"%@.%@", c.className, m.mangledName];
                    self.decls[key] = @((m.isSecretResult ? XTSecDeclSecretResult : 0) |
                                        (m.isVarArgs ? XTSecDeclVarargs : 0) |
                                        (m.forwardsVarargs ? XTSecDeclForwards : 0));
                    self.params[key] = XTSecParamFlags(m.parameters);
                    }
            }
        }
    }

// ── Names ────────────────────────────────────────────────────────────────
- (void)define:(NSString*)name state:(NSInteger)state
    {
    if (name && self.scopes.count > 0)
        self.scopes.lastObject[name] = @(state);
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

static NSString* _Nullable XTSecClassOf(XTType* _Nullable t);

// The key a method of cls (or of a class it inherits from) named `mangled`
// is collected under, or nil.
- (nullable NSString*)methodKey:(nullable NSString*)mangled inClass:(nullable NSString*)cls
    {
    NSUInteger guard = 0;
    while (mangled && cls && guard++ < 64)
        {
        NSString* key = [NSString stringWithFormat:@"%@.%@", cls, mangled];
        if (self.params[key])
            return key;
        cls = self.parents[cls];
        }
    return nil;
    }

// A function call's key: the function's, or, inside a class, the method it
// calls on self.
- (nullable NSString*)keyOfCall:(XTCallExprNode*)c
    {
    NSString* m = c.resolvedMangledName;
    if (!m || self.params[m])
        return m;
    return [self methodKey:m inClass:self.currentClass];
    }

// A method call's key: the method of the class its receiver names (a static
// call) or is an object of.
- (nullable NSString*)keyOfMethodCall:(XTMethodCallExprNode*)c
    {
    NSString* cls = nil;
    if ([c.receiver isKindOfClass:[XTIdentifierNode class]] &&
        [self.classNames containsObject:((XTIdentifierNode*)c.receiver).identName] &&
        ![self scopeHolding:((XTIdentifierNode*)c.receiver).identName])
        cls = ((XTIdentifierNode*)c.receiver).identName;
    else
        cls = XTSecClassOf(c.receiver.resolvedType);
    return [self methodKey:c.resolvedMangledName inClass:cls];
    }

- (BOOL)nameIsSecret:(NSString*)name
    {
    NSMutableDictionary* sc = [self scopeHolding:name];
    if (sc)
        return [sc[name] integerValue] != XTSecPlain;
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

// A block literal's construction, `BlkImpl$N.mk(captures…)`: its class.
- (nullable XTClassDeclNode*)blkImplOf:(XTMethodCallExprNode*)c
    {
    if (![c.methodName isEqualToString:@"mk"] || ![c.receiver isKindOfClass:[XTIdentifierNode class]])
        return nil;
    NSString* r = ((XTIdentifierNode*)c.receiver).identName;
    return [r hasPrefix:@"BlkImpl$"] ? self.blkImpls[r] : nil;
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
        NSString* key = [self keyOfCall:c];
        return key && ([self.decls[key] integerValue] & XTSecDeclSecretResult);
        }
    if ([e isKindOfClass:[XTMethodCallExprNode class]])
        {
        XTMethodCallExprNode* c = (XTMethodCallExprNode*)e;
        // A block literal (`BlkImpl$N.mk(captures…)`) is secret when it
        // captures a secret value (part 4f).
        if ([self blkImplOf:c])
            {
            for (XTASTNode* a in c.arguments)
                if ([self isSecret:a])
                    return YES;
            return NO;
            }
        NSString* key = [self keyOfMethodCall:c];
        if (key && ([self.decls[key] integerValue] & XTSecDeclSecretResult))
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
    if (sc && [sc[name] integerValue] == XTSecPlain)
        sc[name] = @(XTSecTainted);
    }

// ── -Wsecret-copy ────────────────────────────────────────────────────────
// A number, not a reference: copying it copies the secret itself.
static NSString* _Nullable XTSecClassOf(XTType* _Nullable t);

static BOOL XTSecIsValue(XTType* _Nullable t)
    {
    // A block that holds a secret is one too (part 4f): passed on, it takes
    // the secret with it.
    return t && (t.isInteger || t.isFloating || [XTSecClassOf(t) hasPrefix:@"Blk$"]);
    }

- (void)warnCopyOf:(XTASTNode*)value into:(NSString*)what
    {
    [self.analyzer.diagnostics
        emitWarning:[NSString stringWithFormat:@"a secret value is copied into %@, which is not secret; "
                                               @"declare it secret: or write declassify(...) around the value",
                                               what]
           category:XTWarnSecretCopy
                 at:value.location];
    }

// Is storing into `target` keeping a secret secret? A local or parameter
// declared `secret:`, a secret field or global, a member of a secret value
// or an element of a secret array is; anything else is not.
- (BOOL)isSecretHome:(XTASTNode*)target
    {
    if ([target isKindOfClass:[XTIdentifierNode class]])
        {
        NSString* name = ((XTIdentifierNode*)target).identName;
        NSMutableDictionary* sc = [self scopeHolding:name];
        if (sc)
            return [sc[name] integerValue] == XTSecDeclared;
        return [self fieldIsSecret:name inClass:self.currentClass] || [self.globals containsObject:name];
        }
    if ([target isKindOfClass:[XTMemberAccessNode class]])
        {
        XTMemberAccessNode* m = (XTMemberAccessNode*)target;
        NSString* cls = XTSecClassOf(m.base.resolvedType);
        // A capture of a par block or a block literal: its own rule (part 4d/e).
        if (cls && [self.captures containsObject:cls])
            return YES;
        return [self isSecretHome:m.base] ||
               [self fieldIsSecret:m.memberName inClass:XTSecClassOf(m.base.resolvedType)];
        }
    if ([target isKindOfClass:[XTSubscriptExprNode class]])
        return [self isSecretHome:((XTSubscriptExprNode*)target).base];
    return YES;   // anything else is not a place this follows
    }

static NSString* XTSecDescribe(XTASTNode* target)
    {
    if ([target isKindOfClass:[XTIdentifierNode class]])
        return [NSString stringWithFormat:@"'%@'", ((XTIdentifierNode*)target).identName];
    if ([target isKindOfClass:[XTMemberAccessNode class]])
        return [NSString stringWithFormat:@"field '%@'", ((XTMemberAccessNode*)target).memberName];
    return @"an array element";
    }

// ── -Wsecret-timing ──────────────────────────────────────────────────────
- (void)timing:(nullable XTASTNode*)e what:(NSString*)what
    {
    if (!e || self.currentConstantTime || ![self isSecret:e])
        return;
    [self.analyzer.diagnostics
        emitWarning:[NSString stringWithFormat:@"a secret value %@, so its timing can reveal the secret; "
                                               @"compute it without one, in a :constantTime function, "
                                               @"or write declassify(...) around it if it is public",
                                               what]
           category:XTWarnSecretTiming
                 at:e.location];
    }

static BOOL XTSecIsFormatterName(NSString* n);

- (void)checkArgs:(NSArray<XTASTNode*>*)args of:(NSString*)name mangled:(nullable NSString*)mangled
    {
    [self checkArgs:args of:name mangled:mangled parLoop:NO];
    }

// parLoop: the call is Par.run(chunk, lo, hi), which a loop that runs in
// parallel becomes; a secret there is the loop's bound.
- (void)checkArgs:(NSArray<XTASTNode*>*)args
               of:(NSString*)name
          mangled:(nullable NSString*)mangled
          parLoop:(BOOL)parLoop
    {
    NSArray<NSNumber*>* ps = mangled ? self.params[mangled] : nil;
    NSInteger f = mangled ? [self.decls[mangled] integerValue] : 0;
    if (f & XTSecDeclCCallee)
        {
        // A C function: any secret where its parameter is not secret:, and
        // any in its variadic tail but a formatter's (an error already).
        BOOL fmt = (f & XTSecDeclVarargs) && (XTSecIsFormatterName(name) || (f & XTSecDeclForwards));
        for (NSUInteger i = 0; i < args.count; i++)
            {
            BOOL tail = i >= ps.count;
            if ((tail && (fmt || !(f & XTSecDeclVarargs))) || (!tail && [ps[i] boolValue]) || ![self isSecret:args[i]])
                continue;
            [self.analyzer.diagnostics
                emitWarning:[NSString stringWithFormat:@"a secret value is passed to argument %lu of '%@', a C "
                                                       @"function that does not take it as secret:; declare the "
                                                       @"parameter secret: or write declassify(...) around the value",
                                                       (unsigned long)(i + 1), name]
                   category:XTWarnSecretCopy
                         at:args[i].location];
            }
        return;
        }
    for (NSUInteger i = 0; i < args.count && i < ps.count; i++)
        if (![ps[i] boolValue] && XTSecIsValue(args[i].resolvedType) && [self isSecret:args[i]])
            {
            if (parLoop)
                [self.analyzer.diagnostics
                    emitWarning:@"a secret value is copied into the bound of a loop that runs in parallel, which is "
                                @"not secret; how its work is split can reveal the secret: write declassify(...) "
                                @"around the bound if it is public"
                       category:XTWarnSecretCopy
                             at:args[i].location];
            else
                [self warnCopyOf:args[i]
                            into:[NSString stringWithFormat:@"argument %lu of '%@'", (unsigned long)(i + 1), name]];
            }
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
        BOOL s = [self isSecret:v.initialiser];
        for (XTASTNode* a in v.constructorArgs)
            s = s || [self isSecret:a];
        if (v.isSecret && self.currentClass && self.parBlocks[self.currentClass])
            self.parBlocks[self.currentClass].parHoldsSecret = YES;
        if (s && !v.isSecret && v.initialiser && XTSecIsValue(v.initialiser.resolvedType))
            [self warnCopyOf:v.initialiser into:[NSString stringWithFormat:@"'%@'", v.varName]];
        [self define:v.varName state:v.isSecret ? XTSecDeclared : s ? XTSecTainted : XTSecPlain];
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
        [self timing:i.condition what:@"decides a branch"];
        [self scan:i.thenBlock];
        [self scan:i.elseBlock];
        return;
        }
    if ([n isKindOfClass:[XTWhileNode class]])
        {
        [self scan:((XTWhileNode*)n).condition];
        [self timing:((XTWhileNode*)n).condition what:@"decides a branch"];
        [self scan:((XTWhileNode*)n).body];
        return;
        }
    if ([n isKindOfClass:[XTForCStyleNode class]])
        {
        XTForCStyleNode* f = (XTForCStyleNode*)n;
        [self push];
        [self scan:f.loopInit];
        [self scan:f.condition];
        [self timing:f.condition what:@"decides a branch"];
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
        [self define:var state:[self isSecret:f.collection] ? XTSecTainted : XTSecPlain];
        [self scan:f.body];
        [self pop];
        return;
        }
    if ([n isKindOfClass:[XTSwitchNode class]])
        {
        XTSwitchNode* s = (XTSwitchNode*)n;
        [self scan:s.subject];
        [self timing:s.subject what:@"decides a branch"];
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
            [self define:c.varName state:XTSecPlain];
            [self scan:c.block];
            [self pop];
            }
        return;
        }
    if ([n isKindOfClass:[XTReturnNode class]])
        {
        [self scanAll:((XTReturnNode*)n).values];
        if (!self.currentSecretResult && self.currentFunction)
            for (XTASTNode* v in ((XTReturnNode*)n).values)
                if (XTSecIsValue(v.resolvedType) && [self isSecret:v])
                    [self warnCopyOf:v into:[NSString stringWithFormat:@"the result of '%@'", self.currentFunction]];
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
                [self define:((XTVariableDeclNode*)x).varName
                       state:((XTVariableDeclNode*)x).isSecret ? XTSecDeclared : s ? XTSecTainted : XTSecPlain];
            else if (s)
                [self taint:x];
            }
        return;
        }
    // An expression: its operands first, then what it does.
    [self scanAll:[self operandsOf:n]];
    if ([n isKindOfClass:[XTTernaryExprNode class]])
        [self timing:((XTTernaryExprNode*)n).condition what:@"decides a branch"];
    else if ([n isKindOfClass:[XTSubscriptExprNode class]])
        {
        [self timing:((XTSubscriptExprNode*)n).index what:@"is an array index"];
        for (XTASTNode* x in ((XTSubscriptExprNode*)n).extraIndices)
            [self timing:x what:@"is an array index"];
        }
    else if ([n isKindOfClass:[XTBinaryExprNode class]] &&
             (((XTBinaryExprNode*)n).op == XTBinaryOpDiv || ((XTBinaryExprNode*)n).op == XTBinaryOpMod))
        [self timing:((XTBinaryExprNode*)n).right what:@"is a divisor"];
    if ([n isKindOfClass:[XTAssignExprNode class]])
        {
        XTAssignExprNode* a = (XTAssignExprNode*)n;
        if ([self isSecret:a.rhs])
            {
            // A par block's capture given a secret: the block holds one.
            if ([a.lhs isKindOfClass:[XTMemberAccessNode class]])
                {
                NSString* pc = XTSecClassOf(((XTMemberAccessNode*)a.lhs).base.resolvedType);
                if (pc && self.parBlocks[pc])
                    self.parBlocks[pc].parHoldsSecret = YES;
                }
            // A local already tainted was warned about when it was.
            BOOL already = NO;
            if ([a.lhs isKindOfClass:[XTIdentifierNode class]])
                {
                NSMutableDictionary* sc = [self scopeHolding:((XTIdentifierNode*)a.lhs).identName];
                already = sc && [sc[((XTIdentifierNode*)a.lhs).identName] integerValue] == XTSecTainted;
                }
            if (!already && XTSecIsValue(a.rhs.resolvedType) && ![self isSecretHome:a.lhs])
                [self warnCopyOf:a.rhs into:XTSecDescribe(a.lhs)];
            [self taint:a.lhs];
            }
        }
    else if ([n isKindOfClass:[XTCallExprNode class]])
        {
        XTCallExprNode* c = (XTCallExprNode*)n;
        NSString* key = [self keyOfCall:c];
        [self checkFormatter:c.calleeName mangled:key args:c.arguments];
        [self checkArgs:c.arguments of:c.calleeName mangled:key];
        }
    else if ([n isKindOfClass:[XTMethodCallExprNode class]])
        {
        XTMethodCallExprNode* c = (XTMethodCallExprNode*)n;
        // A block literal: each capture given a secret is a secret field of
        // its class, wiped when the block is freed (part 4f). The literal's
        // own construction is no copy to warn about.
        XTClassDeclNode* blk = [self blkImplOf:c];
        if (blk)
            {
            for (XTASTNode* a in c.arguments)
                {
                if (![a isKindOfClass:[XTIdentifierNode class]] || ![self isSecret:a])
                    continue;
                NSString* nm = ((XTIdentifierNode*)a).identName;
                for (XTVariableDeclNode* iv in blk.ivars)
                    if ([iv.varName isEqualToString:nm])
                        {
                        iv.isSecret = YES;
                        [self.fields addObject:[NSString stringWithFormat:@"%@.%@", blk.className, nm]];
                        }
                }
            return;
            }
        // A Coder writes what its encode methods take in the clear; only
        // encodeSecret and encodeSecretBuffer keep a secret secret (part 5).
        // Any secret given to another, pointer or number, warns.
        if ([XTSecClassOf(c.receiver.resolvedType) isEqualToString:@"Coder"] && [c.methodName hasPrefix:@"encode"] &&
            ![c.methodName isEqualToString:@"encodeSecret"] && ![c.methodName isEqualToString:@"encodeSecretBuffer"])
            {
            for (XTASTNode* a in c.arguments)
                if ([self isSecret:a])
                    [self.analyzer.diagnostics
                        emitWarning:[NSString stringWithFormat:@"a secret value is passed to Coder's '%@', which "
                                                               @"archives it in the clear; write it with encodeSecret "
                                                               @"(Coder.archiveSecretIn), or declassify(...) it",
                                                               c.methodName]
                           category:XTWarnSecretCopy
                                 at:a.location];
            return;
            }
        if (!([c.methodName isEqualToString:@"appendFormat"] && [self isSecret:c.receiver]))
            [self checkFormatter:c.methodName mangled:[self keyOfMethodCall:c] args:c.arguments];
        BOOL parLoop = [c.methodName isEqualToString:@"run"] && [c.receiver isKindOfClass:[XTIdentifierNode class]] &&
                       [((XTIdentifierNode*)c.receiver).identName isEqualToString:@"Par"];
        [self checkArgs:c.arguments of:c.methodName mangled:[self keyOfMethodCall:c] parLoop:parLoop];
        }
    }

- (void)body:(nullable XTASTNode*)body
      params:(NSArray<XTParamNode*>*)params
        name:(NSString*)name
secretResult:(BOOL)secretResult
constantTime:(BOOL)constantTime
    {
    if (!body)
        return;
    self.currentFunction = name;
    self.currentSecretResult = secretResult;
    self.currentConstantTime = constantTime;
    [self push];
    for (XTParamNode* p in params)
        [self define:p.paramName state:p.isSecret ? XTSecDeclared : XTSecPlain];
    [self scan:body];
    [self pop];
    self.currentFunction = nil;
    }

- (void)run:(XTProgramNode*)program
    {
    [self collect:program];
    for (XTASTNode* d in program.declarations)
        {
        if ([d isKindOfClass:[XTFunctionDeclNode class]])
            {
            self.currentClass = nil;
            XTFunctionDeclNode* f = (XTFunctionDeclNode*)d;
            [self body:f.body
                  params:f.parameters
                    name:f.funcName
            secretResult:f.isSecretResult
            constantTime:f.isConstantTime];
            }
        else if ([d isKindOfClass:[XTClassDeclNode class]])
            {
            XTClassDeclNode* c = (XTClassDeclNode*)d;
            self.currentClass = c.className;
            for (XTMethodDeclNode* m in c.methods)
                [self body:m.body
                      params:m.parameters
                        name:m.methodName
                secretResult:m.isSecretResult
                constantTime:m.isConstantTime];
            self.currentClass = nil;
            }
        }
    // A block that holds a secret runs on the CPU: a device it names is refused.
    for (XTClassDeclNode* c in self.parOrder)
        {
        if (!c.parHoldsSecret)
            continue;
        for (XTMethodDeclNode* m in c.methods)
            {
            if (![m.methodName isEqualToString:@"defaultDevice"] || ![m.body isKindOfClass:[XTBlockNode class]])
                continue;
            XTASTNode* st = ((XTBlockNode*)m.body).statements.firstObject;
            XTASTNode* v = [st isKindOfClass:[XTReturnNode class]] ? ((XTReturnNode*)st).values.firstObject : nil;
            if ([v isKindOfClass:[XTLiteralIntNode class]] && ((XTLiteralIntNode*)v).intValue >= 2)
                [self.analyzer.diagnostics
                    emitError:@"this 'par' block holds a secret, which is never copied to a device, so it runs "
                              @"on the CPU: ':device(gpu)', ':device(gpus)' and ':device(all)' cannot be kept; "
                              @"write ':device(cpu)'"
                           at:c.location];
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
    c.classNames = [NSMutableSet set];
    c.fields = [NSMutableSet set];
    c.parents = [NSMutableDictionary dictionary];
    c.globals = [NSMutableSet set];
    c.params = [NSMutableDictionary dictionary];
    c.captures = [NSMutableSet set];
    c.parBlocks = [NSMutableDictionary dictionary];
    c.parOrder = [NSMutableArray array];
    c.blkImpls = [NSMutableDictionary dictionary];
    c.scopes = [NSMutableArray array];
    [c run:program];
    }

@end
