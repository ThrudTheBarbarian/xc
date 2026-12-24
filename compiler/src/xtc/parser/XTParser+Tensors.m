//
//  XTParser+Tensors.m
//  xcc
//
//  Tensor types. `tensor<T, R>` is a value type: a view of an ARC-managed
//  TensorStorage (an element offset, R shapes and R strides, counted in
//  elements), with the element type T in the static type. Each (T, R) the
//  unit uses becomes a class the compiler writes, `__tensor_<T>_<R>`, held
//  by value, so copies, parameters, returns, fields and scope exits retain
//  and release the storage as for any stack instance. Its index operator
//  reads and writes elements; its methods are the members (shape, stride,
//  rank, count, isContiguous, data or, for
//  f4, bytes). Mirrored in the port's parser, text
//  for text.
//

#import "XTParser.h"
#import "XTParser+Private.h"
#import "XTLexer.h"
#import "XTToken.h"
#import "XTType.h"
#import "XTTypeTable.h"
#import "XTDiagnosticEngine.h"

@implementation XTParser (Tensors)

// The canonical element name of a tensor's element token, or nil when the
// token names no type at all.
static NSString* XTTensorElemName(XTToken* e)
    {
    if (e.isTypeKeyword)
        {
        if ([e.value isEqualToString:@"float"])
            return @"f32";
        if ([e.value isEqualToString:@"double"])
            return @"f64";
        return e.value;
        }
    if (e.type == XTTokenIdentifier)
        return e.value;
    return nil;
    }

static BOOL XTMxParts(NSString* elem, NSString* _Nullable* _Nullable e, NSInteger* b, NSInteger* axis);
static BOOL XTMxClass(NSString* name, NSString* _Nullable* _Nullable e, NSInteger* b, NSInteger* A, NSInteger* rank);
static NSString* XTMxAxisClass(NSString* name, NSInteger a2);
static NSString* XTMxSpelling(NSString* elem);
static BOOL XTMxTileParts(NSString* elem, NSString* _Nullable* _Nullable e, NSInteger* r, NSInteger* c, NSInteger* scode);

// The size of one element in bits, or 0 for a type a tensor does not hold.
static NSUInteger XTTensorElemBits(NSString* e)
    {
    if ([e hasPrefix:@"mx$"])
        {
        NSString* en = nil;
        NSInteger b = 0, axis = -1, c = 0;
        if (!XTMxParts(e, &en, &b, &axis) && !XTMxTileParts(e, &en, &b, &c, &axis))
            return 0;
        return [en isEqualToString:@"f4"] ? 4 : 8;
        }
    if ([e hasPrefix:@"f8$"])
        return 8;
    if ([e hasPrefix:@"f16$"])
        return 16;
    NSDictionary<NSString*, NSNumber*>* bits = @{
        @"i8" : @8, @"u8" : @8, @"bool" : @8, @"f8" : @8,
        @"i16" : @16, @"u16" : @16, @"f16" : @16, @"bf16" : @16,
        @"i32" : @32, @"u32" : @32, @"f32" : @32,
        @"i64" : @64, @"u64" : @64, @"f64" : @64,
        @"f4" : @4
    };
    return bits[e].unsignedIntegerValue;
    }

// An element type as the source writes it: a pack's canonical name
// `f8$e5m2` is `f8:pack(e5m2)`, `f8$e4m3$ieee` is `f8:pack(e4m3, ieee)`.
static NSString* XTTensorElemSource(NSString* e)
    {
    if ([e hasPrefix:@"mx$"])
        return XTMxSpelling(e);
    NSArray<NSString*>* parts = [e componentsSeparatedByString:@"$"];
    if (parts.count < 2)
        return e;
    if (parts.count == 2)
        return [NSString stringWithFormat:@"%@:pack(%@)", parts[0], parts[1]];
    return [NSString stringWithFormat:@"%@:pack(%@, %@)", parts[0], parts[1], parts[2]];
    }

// `tensor<T, R>` as the source writes it, from the class name.
static NSString* XTTensorSpelling(NSString* name)
    {
    NSString* body = [name substringFromIndex:9];
    NSRange us = [body rangeOfString:@"_" options:NSBackwardsSearch];
    if (us.location == NSNotFound)
        return name;
    NSString* elem = [[body substringToIndex:us.location] stringByReplacingOccurrencesOfString:@"_" withString:@"$"];
    return [NSString stringWithFormat:@"tensor<%@, %@>", XTTensorElemSource(elem), [body substringFromIndex:us.location + 1]];
    }

/****************************************************************************\
|* Block-scaled (MX) storage. `mx<E, B>` and `mx<E, B, axis: n>` become one
|* identifier, `mx$<E>$<B>` or `mx$<E>$<B>$a<n>`, legal only as a tensor's
|* element type; `mxfp8`, `mxfp8e5`, `mxfp4` and `mxint8` name the OCP
|* formats. A tensor of one keeps its elements in its storage and one ue8m0
|* scale byte per block of B elements along the blocked axis (the last unless
|* the type says) in the storage's `scales`. The port writes the same text.
\****************************************************************************/

// The element format of an mx element type: 0 f8 (E4M3), 1 f8:pack(e5m2),
// 2 f4, 3 i8; -1 for any other.
static NSInteger XTMxCode(NSString* e)
    {
    NSArray<NSString*>* codes = @[ @"f8", @"f8$e5m2", @"f4", @"i8" ];
    NSUInteger k = [codes indexOfObject:e];
    return k == NSNotFound ? -1 : (NSInteger)k;
    }

// The canonical element name of an mx format: `mx$f4$32`, `mx$f8$e5m2$16$a0`.
static NSString* XTMxElemName(NSString* e, NSInteger b, NSInteger axis)
    {
    if (axis >= 0)
        return [NSString stringWithFormat:@"mx$%@$%ld$a%ld", e, (long)b, (long)axis];
    return [NSString stringWithFormat:@"mx$%@$%ld", e, (long)b];
    }

// A predefined name's element name, else the name itself.
static NSString* XTMxPredefined(NSString* n)
    {
    NSDictionary<NSString*, NSString*>* m = @{
        @"mxfp8" : @"mx$f8$32", @"mxfp8e5" : @"mx$f8$e5m2$32", @"mxfp4" : @"mx$f4$32", @"mxint8" : @"mx$i8$32",
        @"fp8block" : @"mx$f8$128x128$sbf16", @"fp8block32" : @"mx$f8$128x128$sf32"
    };
    return m[n] ?: n;
    }

// The parts of an mx element name: its element type, block length and
// blocked axis (-1 when the type gives none). NO for any other name.
static BOOL XTMxParts(NSString* elem, NSString* _Nullable* _Nullable e, NSInteger* b, NSInteger* axis)
    {
    if (![elem hasPrefix:@"mx$"])
        return NO;
    NSArray<NSString*>* parts = [[elem substringFromIndex:3] componentsSeparatedByString:@"$"];
    NSUInteger n = parts.count;
    NSInteger ax = -1;
    if (n >= 2 && [parts[n - 1] hasPrefix:@"a"])
        {
        NSString* d = [parts[n - 1] substringFromIndex:1];
        if (d.length != 1 || [d characterAtIndex:0] < '0' || [d characterAtIndex:0] > '7')
            return NO;
        ax = [d integerValue];
        n--;
        }
    if (n < 2)
        return NO;
    NSString* bs = parts[n - 1];
    if (bs.length == 0 || bs.length > 3)
        return NO;
    for (NSUInteger k = 0; k < bs.length; k++)
        if ([bs characterAtIndex:k] < '0' || [bs characterAtIndex:k] > '9')
            return NO;
    NSString* en = [[parts subarrayWithRange:NSMakeRange(0, n - 1)] componentsJoinedByString:@"$"];
    if (XTMxCode(en) < 0 || bs.integerValue < 1 || bs.integerValue > 256)
        return NO;
    if (e)
        *e = en;
    *b = bs.integerValue;
    *axis = ax;
    return YES;
    }

/****************************************************************************\
|* Tile-scaled storage. `mx<E, R x C>` and `mx<E, R x C, scale: S>` become
|* `mx$<E>$<R>x<C>$s<S>`, the scale always named: one scale of type S per
|* R x C tile of a tensor's last two dimensions. S is e8m0 (ue8m0), bf16,
|* f16 or f32; a type that names none takes XTMxTileDefaultScale. `fp8block`
|* and `fp8block32` name the 128 x 128 FP8 checkpoints' formats. The port
|* writes the same text.
\****************************************************************************/

// The scale types a tile takes, by code (TensorStorage.xc's).
static NSArray<NSString*>* XTMxScaleNames(void)
    {
    return @[ @"e8m0", @"bf16", @"f16", @"f32" ];
    }

// The scale of a tile whose type names none.
static NSString* XTMxTileDefaultScale(void)
    {
    return @"e8m0";
    }

// The canonical element name of a tile-scaled format: `mx$f8$128x128$sbf16`.
static NSString* XTMxTileName(NSString* e, NSInteger r, NSInteger c, NSString* scale)
    {
    return [NSString stringWithFormat:@"mx$%@$%ldx%ld$s%@", e, (long)r, (long)c, scale];
    }

// Is the text a decimal number of 1 to 3 digits from 1 to 256?
static NSInteger XTMxTileSide(NSString* d)
    {
    if (d.length == 0 || d.length > 3)
        return 0;
    for (NSUInteger k = 0; k < d.length; k++)
        if ([d characterAtIndex:k] < '0' || [d characterAtIndex:k] > '9')
            return 0;
    NSInteger v = d.integerValue;
    return v >= 1 && v <= 256 ? v : 0;
    }

// The parts of a tile-scaled element name: its element type, tile rows and
// columns, and the scale's code. NO for any other name.
static BOOL XTMxTileParts(NSString* elem, NSString* _Nullable* _Nullable e, NSInteger* r, NSInteger* c, NSInteger* scode)
    {
    if (![elem hasPrefix:@"mx$"])
        return NO;
    NSArray<NSString*>* parts = [[elem substringFromIndex:3] componentsSeparatedByString:@"$"];
    NSUInteger n = parts.count;
    if (n < 3 || ![parts[n - 1] hasPrefix:@"s"])
        return NO;
    NSUInteger k = [XTMxScaleNames() indexOfObject:[parts[n - 1] substringFromIndex:1]];
    NSArray<NSString*>* rc = [parts[n - 2] componentsSeparatedByString:@"x"];
    if (k == NSNotFound || rc.count != 2)
        return NO;
    NSInteger tr = XTMxTileSide(rc[0]), tc = XTMxTileSide(rc[1]);
    NSString* en = [[parts subarrayWithRange:NSMakeRange(0, n - 2)] componentsJoinedByString:@"$"];
    if (tr == 0 || tc == 0 || XTMxCode(en) < 0)
        return NO;
    if (e)
        *e = en;
    *r = tr;
    *c = tc;
    *scode = (NSInteger)k;
    return YES;
    }

// An mx element name as the source writes it: the OCP name when it is one,
// else `mx<E, B>` or `mx<E, B, axis: n>`, the element in its canonical name.
static NSString* XTMxSpelling(NSString* elem)
    {
    NSString* e = nil;
    NSInteger b = 0, axis = -1, c = 0, sc = 0;
    if (XTMxTileParts(elem, &e, &b, &c, &sc))
        {
        for (NSString* nm in @[ @"fp8block", @"fp8block32" ])
            if ([XTMxPredefined(nm) isEqualToString:elem])
                return nm;
        return [NSString stringWithFormat:@"mx<%@, %ld x %ld, scale: %@>", e, (long)b, (long)c, XTMxScaleNames()[(NSUInteger)sc]];
        }
    if (!XTMxParts(elem, &e, &b, &axis))
        return elem;
    for (NSString* nm in @[ @"mxfp8", @"mxfp8e5", @"mxfp4", @"mxint8" ])
        if ([XTMxPredefined(nm) isEqualToString:elem])
            return nm;
    if (axis >= 0)
        return [NSString stringWithFormat:@"mx<%@, %ld, axis: %ld>", e, (long)b, (long)axis];
    return [NSString stringWithFormat:@"mx<%@, %ld>", e, (long)b];
    }

// Does a token spell a decimal integer of at most `digits` digits?
static BOOL XTMxDecimal(XTToken* t, NSUInteger digits)
    {
    if (t.type != XTTokenIntLiteral || t.value.length == 0 || t.value.length > digits)
        return NO;
    for (NSUInteger k = 0; k < t.value.length; k++)
        if ([t.value characterAtIndex:k] < '0' || [t.value characterAtIndex:k] > '9')
            return NO;
    return YES;
    }

// The element name of an element token: a tensor element type, or nil. Packs
// are fused already; a predefined mx name is its element name.
static NSString* _Nullable XTTensorElemNameOrMx(XTToken* e)
    {
    NSString* n = XTTensorElemName(e);
    return n && e.type == XTTokenIdentifier ? XTMxPredefined(n) : n;
    }

/****************************************************************************\
|* The views a unit takes, read from its tokens before the parse. A slice
|* `t[a..b, .., i]` is a pattern of one letter for each position: `i` an
|* index, `r` a..b, `R` a...b, `f` a.. (or a...), `t` ..b, `T` ...b and `a`
|* `..` alone; a subscript with no range is not a slice. `x.view(…)`,
|* `x.reshape(…)` and `x.broadcast(…)` give the ranks of their results, one
|* for each argument. The port reads the same.
\****************************************************************************/
static void XTTensorViewUses(NSArray<XTToken*>* t, NSMutableArray<NSString*>* patterns, NSMutableIndexSet* shapeRanks,
                             NSMutableIndexSet* bcastRanks)
    {
    NSUInteger n = t.count;
    for (NSUInteger i = 0; i < n; i++)
        {
        XTTokenType ty = t[i].type;
        if (ty == XTTokenDot && i + 2 < n && t[i + 1].type == XTTokenIdentifier && t[i + 2].type == XTTokenLParen)
            {
            NSString* m = t[i + 1].value;
            BOOL shape = [m isEqualToString:@"view"] || [m isEqualToString:@"reshape"];
            BOOL bcast = [m isEqualToString:@"broadcast"];
            if (!shape && !bcast)
                continue;
            NSInteger depth = 0;
            NSUInteger commas = 0;
            BOOL any = NO;
            for (NSUInteger j = i + 2; j < n; j++)
                {
                XTTokenType u = t[j].type;
                if (u == XTTokenLParen || u == XTTokenLBracket || u == XTTokenLBrace)
                    depth++;
                else if (u == XTTokenRParen || u == XTTokenRBracket || u == XTTokenRBrace)
                    depth--;
                if (depth == 0)
                    break;
                if (j > i + 2)
                    any = YES;
                if (depth == 1 && u == XTTokenComma)
                    commas++;
                }
            NSUInteger args = any ? commas + 1 : 0;
            if (args >= 1 && args <= 8)
                [(shape ? shapeRanks : bcastRanks) addIndex:args];
            continue;
            }
        if (ty != XTTokenLBracket)
            continue;
        NSMutableString* pat = [NSMutableString string];
        BOOL range = NO, ok = YES, dots = NO, incl = NO;
        NSUInteger before = 0, after = 0;
        NSInteger depth = 0;
        for (NSUInteger j = i + 1; j < n && ok; j++)
            {
            XTTokenType u = t[j].type;
            if (depth == 0 && (u == XTTokenComma || u == XTTokenRBracket))
                {
                if (!dots && before == 0)
                    ok = NO;
                else if (!dots)
                    [pat appendString:@"i"];
                else
                    {
                    range = YES;
                    if (before && after)
                        [pat appendString:incl ? @"R" : @"r"];
                    else if (before)
                        [pat appendString:@"f"];
                    else if (after)
                        [pat appendString:incl ? @"T" : @"t"];
                    else
                        [pat appendString:@"a"];
                    }
                dots = incl = NO;
                before = after = 0;
                if (u == XTTokenRBracket)
                    break;
                continue;
                }
            if (u == XTTokenLParen || u == XTTokenLBracket || u == XTTokenLBrace)
                depth++;
            else if (u == XTTokenRParen || u == XTTokenRBracket || u == XTTokenRBrace)
                {
                if (--depth < 0)
                    ok = NO;
                }
            else if (u == XTTokenSemicolon || u == XTTokenEOF)
                ok = NO;
            if (depth == 0 && (u == XTTokenDotDot || u == XTTokenEllipsis) && !dots)
                {
                dots = YES;
                incl = u == XTTokenEllipsis;
                continue;
                }
            if (dots)
                after++;
            else
                before++;
            }
        if (ok && range && pat.length <= 8 && ![patterns containsObject:pat])
            [patterns addObject:pat];
        }
    }

// The rank a class name ends in.
static NSUInteger XTTensorNameRank(NSString* name)
    {
    return (NSUInteger)[name substringFromIndex:name.length - 1].integerValue;
    }

// The kept dimensions of a slice pattern: its ranges.
static NSUInteger XTTensorPatternRank(NSString* p)
    {
    NSUInteger r = 0;
    for (NSUInteger k = 0; k < p.length; k++)
        if ([p characterAtIndex:k] != 'i')
            r++;
    return r;
    }

// The element name of a tensor class name: `__tensor_f8_e5m2_2` holds
// `f8$e5m2`.
static NSString* XTTensorNameElem(NSString* name)
    {
    NSString* body = [name substringFromIndex:9];
    NSRange us = [body rangeOfString:@"_" options:NSBackwardsSearch];
    if (us.location == NSNotFound)
        return body;
    return [[body substringToIndex:us.location] stringByReplacingOccurrencesOfString:@"_" withString:@"$"];
    }

// The class of a slice `p` of an mx tensor class: its blocked dimension
// counted among the kept ones, or, when an index takes it, a copy whose
// blocks run along its last dimension.
static NSString* XTMxSliceResult(NSString* name, NSString* p)
    {
    NSString* e = nil;
    NSInteger b = 0, axis = -1;
    NSInteger rank = (NSInteger)XTTensorNameRank(name);
    XTMxParts(XTTensorNameElem(name), &e, &b, &axis);
    NSInteger A = axis < 0 ? rank - 1 : axis;
    NSInteger r = (NSInteger)XTTensorPatternRank(p);
    NSInteger a2 = -1;
    if ([p characterAtIndex:(NSUInteger)A] != 'i')
        a2 = (NSInteger)XTTensorPatternRank([p substringToIndex:(NSUInteger)A]);
    NSString* e2 = XTMxElemName(e, b, a2 < 0 || a2 == r - 1 ? -1 : a2);
    return [NSString stringWithFormat:@"__tensor_%@_%ld", [e2 stringByReplacingOccurrencesOfString:@"$" withString:@"_"], (long)r];
    }

// The class of a slice `p` of a tile-scaled tensor class: the same format
// at the pattern's rank, or nil when an index takes one of the last two
// dimensions (sema refuses that slice).
static NSString* _Nullable XTMxTileSliceResult(NSString* name, NSString* p)
    {
    NSUInteger rank = XTTensorNameRank(name);
    if ([p characterAtIndex:rank - 2] == 'i' || [p characterAtIndex:rank - 1] == 'i')
        return nil;
    return [NSString stringWithFormat:@"%@%lu", [name substringToIndex:name.length - 1], (unsigned long)XTTensorPatternRank(p)];
    }

// The class of a tile-scaled tensor's scales: tensor<u8, R> for e8m0, else
// tensor<S, R>.
static NSString* XTMxTileScaleClass(NSInteger scode, NSInteger rank)
    {
    return [NSString stringWithFormat:@"__tensor_%@_%ld", scode == 0 ? @"u8" : XTMxScaleNames()[(NSUInteger)scode], (long)rank];
    }

// The classes an mx tensor class's elements() and scales() give, added to
// the names.
static void XTMxAddParts(NSMutableArray<NSString*>* names, NSString* nm)
    {
    NSString* e = nil;
    NSInteger b = 0, axis = -1, c = 0;
    BOOL tile = [nm hasPrefix:@"__tensor_mx_"] && XTMxTileParts(XTTensorNameElem(nm), &e, &b, &c, &axis);
    if (!tile && (![nm hasPrefix:@"__tensor_mx_"] || !XTMxParts(XTTensorNameElem(nm), &e, &b, &axis)))
        return;
    unsigned long r = (unsigned long)XTTensorNameRank(nm);
    NSString* en = [NSString stringWithFormat:@"__tensor_%@_%lu", [e stringByReplacingOccurrencesOfString:@"$" withString:@"_"], r];
    NSString* un = tile ? XTMxTileScaleClass(axis, (NSInteger)r) : [NSString stringWithFormat:@"__tensor_u8_%lu", r];
    if (![names containsObject:en])
        [names addObject:en];
    if (![names containsObject:un])
        [names addObject:un];
    }

// The classes the views give: each element type's class of every rank the
// unit views, reshapes or broadcasts to, then each slice's result, until
// none is new. In order, so both compilers write the same classes.
static void XTTensorCloseNames(NSMutableArray<NSString*>* names, NSArray<NSString*>* patterns, NSIndexSet* shapeRanks,
                               NSIndexSet* bcastRanks)
    {
    NSMutableIndexSet* ranks = [shapeRanks mutableCopy];
    [ranks addIndexes:bcastRanks];
    for (NSUInteger q = 0; q < names.count; q++)
        XTMxAddParts(names, names[q]);
    NSMutableArray<NSString*>* prefixes = [NSMutableArray array];
    for (NSString* nm in names)
        {
        // An mx tensor takes no view(), reshape() or broadcast().
        NSString* pre = [nm substringToIndex:nm.length - 1];
        if (![prefixes containsObject:pre] && ![pre hasPrefix:@"__tensor_mx_"])
            [prefixes addObject:pre];
        }
    for (NSString* pre in prefixes)
        for (NSUInteger r = 1; r <= 8; r++)
            if ([ranks containsIndex:r])
                {
                NSString* nm = [NSString stringWithFormat:@"%@%lu", pre, (unsigned long)r];
                if (![names containsObject:nm])
                    [names addObject:nm];
                }
    for (NSUInteger q = 0; q < names.count; q++)
        {
        NSString* nm = names[q];
        for (NSString* p in patterns)
            {
            NSUInteger r = XTTensorPatternRank(p);
            if (p.length != XTTensorNameRank(nm) || r == 0)
                continue;
            NSInteger tr = 0, tc = 0, tsc = 0;
            NSString* res = XTMxTileParts(XTTensorNameElem(nm), nil, &tr, &tc, &tsc) ? XTMxTileSliceResult(nm, p)
                            : [nm hasPrefix:@"__tensor_mx_"]                          ? XTMxSliceResult(nm, p)
                                                                                      : [NSString stringWithFormat:@"%@%lu", [nm substringToIndex:nm.length - 1],
                                                                                                                   (unsigned long)r];
            if (res && ![names containsObject:res])
                [names addObject:res];
            }
        XTMxAddParts(names, nm);
        }
    }

/****************************************************************************\
|* `mx < E , B >` and `mx < E , B , axis : n >` become one identifier, the
|* element name XTMxElemName gives. E is f8 (E4M3), f8:pack(e5m2), f4 or i8;
|* B a decimal constant from 1 to 256, even for f4 (so a block starts on a
|* byte); n a dimension. Runs after the packs are fused. As the port's
|* fuseMxTypes.
\****************************************************************************/
- (void)fuseMxTypes:(NSMutableArray<XTToken*>*)t
    {
    NSUInteger n = t.count;
    for (NSUInteger i = 0; i + 2 < n; i++)
        {
        XTToken* tk = t[i];
        if (tk.type != XTTokenIdentifier || ![tk.value isEqualToString:@"mx"] || t[i + 1].type != XTTokenLess)
            continue;
        XTToken* e = t[i + 2];
        NSString* en = XTTensorElemName(e);
        if (!e.isTypeKeyword && !(e.type == XTTokenIdentifier && (XTTensorElemBits(en) > 0 || [en rangeOfString:@"$"].location != NSNotFound)))
            continue;
        NSUInteger len = 0;
        // `R x C` tiles: where the block length's tokens end.
        NSUInteger bend = i + 5;
        BOOL tile = i + 7 < n && t[i + 4].type == XTTokenIntLiteral && t[i + 5].type == XTTokenIdentifier &&
                    [t[i + 5].value isEqualToString:@"x"] && t[i + 6].type == XTTokenIntLiteral;
        if (tile)
            bend = i + 7;
        XTToken* st = nil;
        if (bend < n && t[i + 3].type == XTTokenComma && t[i + 4].type == XTTokenIntLiteral)
            {
            if (t[bend].type == XTTokenGreater)
                len = bend + 1 - i;
            else if (bend + 4 < n && t[bend].type == XTTokenComma && t[bend + 1].type == XTTokenIdentifier &&
                     [t[bend + 1].value isEqualToString:@"axis"] && t[bend + 2].type == XTTokenColon &&
                     t[bend + 3].type == XTTokenIntLiteral && t[bend + 4].type == XTTokenGreater)
                len = bend + 5 - i;
            else if (bend + 4 < n && t[bend].type == XTTokenComma && t[bend + 1].type == XTTokenIdentifier &&
                     [t[bend + 1].value isEqualToString:@"scale"] && t[bend + 2].type == XTTokenColon &&
                     XTTensorElemName(t[bend + 3]) && t[bend + 4].type == XTTokenGreater)
                {
                len = bend + 5 - i;
                st = t[bend + 3];
                }
            }
        if (len == 0)
            {
            [self.diagnostics emitError:@"a block-scaled format is written mx<E, B>, mx<E, B, axis: n> or mx<E, R x C, scale: S>, "
                                        @"as in mx<f4, 32>"
                                     at:tk.location];
            continue;
            }
        if (tile && st == nil && len == bend + 5 - i)
            {
            [self.diagnostics emitError:@"R x C tiles cover a tensor's last two dimensions, so mx<E, R x C> takes no axis"
                                     at:t[bend + 1].location];
            len = bend + 5 - i;
            }
        // The scale: e8m0 (also written ue8m0), bf16, f16 or f32.
        NSString* scale = tile ? XTMxTileDefaultScale() : @"e8m0";
        if (st)
            {
            NSString* sv = XTTensorElemName(st);
            if ([sv isEqualToString:@"ue8m0"])
                sv = @"e8m0";
            if (![XTMxScaleNames() containsObject:sv])
                [self.diagnostics emitError:[NSString stringWithFormat:@"an mx scale is e8m0 (ue8m0), bf16, f16 or f32, not '%@'", st.value]
                                         at:st.location];
            else if (!tile && ![sv isEqualToString:@"e8m0"])
                [self.diagnostics emitError:[NSString stringWithFormat:@"a block of B elements, mx<E, B>, takes the OCP scale e8m0; "
                                                                       @"a scale of type %@ needs R x C tiles, as in "
                                                                       @"mx<f8, 128 x 128, scale: %@>",
                                                                       sv, sv]
                                         at:st.location];
            else
                scale = sv;
            }
        if (tile)
            {
            if (XTMxCode(en) < 0)
                {
                [self.diagnostics emitError:[NSString stringWithFormat:@"an mx element type is f8:pack(e4m3), f8:pack(e5m2), f4 or "
                                                                       @"i8, not '%@'",
                                                                       en]
                                         at:e.location];
                en = @"f8";
                }
            NSInteger side[2] = { 0, 0 };
            for (NSUInteger q = 0; q < 2; q++)
                {
                XTToken* dt = t[i + 4 + 2 * q];
                side[q] = XTMxDecimal(dt, 3) ? dt.value.integerValue : 0;
                if (side[q] < 1 || side[q] > 256)
                    {
                    [self.diagnostics emitError:[NSString stringWithFormat:@"an mx tile's rows and columns are constants from 1 to "
                                                                           @"256, not '%@'",
                                                                           dt.value]
                                             at:dt.location];
                    side[q] = 128;
                    }
                }
            XTToken* fusedTile = [[XTToken alloc] initWithType:XTTokenIdentifier value:XTMxTileName(en, side[0], side[1], scale)
                                                      location:tk.location];
            [t replaceObjectsInRange:NSMakeRange(i, len) withObjectsFromArray:@[ fusedTile ]];
            n = t.count;
            continue;
            }
        if (XTMxCode(en) < 0)
            {
            [self.diagnostics emitError:[NSString stringWithFormat:@"an mx element type is f8:pack(e4m3), f8:pack(e5m2), f4 or "
                                                                   @"i8, not '%@'",
                                                                   en]
                                     at:e.location];
            en = @"f4";
            }
        XTToken* bt = t[i + 4];
        NSInteger b = XTMxDecimal(bt, 3) ? bt.value.integerValue : 0;
        if (b < 1 || b > 256)
            {
            [self.diagnostics emitError:[NSString stringWithFormat:@"an mx block length is a constant from 1 to 256, not '%@'",
                                                                   bt.value]
                                     at:bt.location];
            b = 32;
            }
        else if ([en isEqualToString:@"f4"] && b % 2 != 0)
            {
            [self.diagnostics emitError:[NSString stringWithFormat:@"an f4 block holds an even number of elements, so each "
                                                                   @"block starts on a byte, not %ld",
                                                                   (long)b]
                                     at:bt.location];
            b = b + 1;
            }
        NSInteger axis = -1;
        if (len == 10 && st == nil)
            {
            XTToken* at = t[i + 8];
            axis = XTMxDecimal(at, 1) && [at.value characterAtIndex:0] <= '7' ? at.value.integerValue : -1;
            if (axis < 0)
                [self.diagnostics emitError:[NSString stringWithFormat:@"the blocked axis is a dimension from 0 to 7, not '%@'",
                                                                       at.value]
                                         at:at.location];
            }
        XTToken* fused = [[XTToken alloc] initWithType:XTTokenIdentifier value:XTMxElemName(en, b, axis) location:tk.location];
        [t replaceObjectsInRange:NSMakeRange(i, len) withObjectsFromArray:@[ fused ]];
        n = t.count;
        }
    }

/****************************************************************************\
|* An mx format anywhere but a tensor's element type: an error, and the
|* token read as f32 from there on. A predefined name counts where it is
|* used as a type: before a name, or alone in parentheses. As the port's
|* refuseLooseMx.
\****************************************************************************/
- (BOOL)refuseLooseMx:(NSMutableArray<XTToken*>*)t
    {
    BOOL any = NO;
    NSUInteger n = t.count;
    for (NSUInteger i = 0; i < n; i++)
        {
        XTToken* tk = t[i];
        if (tk.type != XTTokenIdentifier)
            continue;
        NSString* v = tk.value;
        BOOL loose = [v hasPrefix:@"mx$"];
        if (!loose && ![XTMxPredefined(v) isEqualToString:v])
            loose = (i + 1 < n && t[i + 1].type == XTTokenIdentifier) ||
                    (i > 0 && i + 1 < n && t[i - 1].type == XTTokenLParen && t[i + 1].type == XTTokenRParen);
        if (!loose)
            continue;
        NSString* sp = [v hasPrefix:@"mx$"] ? XTMxSpelling(v) : v;
        [self.diagnostics emitError:[NSString stringWithFormat:@"block-scaled formats are tensor storage; use tensor<%@, R>", sp]
                                 at:tk.location];
        t[i] = [[XTToken alloc] initWithType:XTTokenFloat value:@"float" location:tk.location];
        any = YES;
        }
    return any;
    }

// The index of the `}` that closes `class Tensor` (Tensor.xc) in the unit's
// tokens, or NSNotFound. As the port's tensorClassEnd.
static NSUInteger XTTensorClassEnd(NSArray<XTToken*>* t)
    {
    for (NSUInteger i = 0; i + 1 < t.count; i++)
        {
        if (t[i].type != XTTokenClass || t[i + 1].type != XTTokenIdentifier || ![t[i + 1].value isEqualToString:@"Tensor"])
            continue;
        NSUInteger j = i + 2;
        while (j < t.count && t[j].type != XTTokenLBrace && t[j].type != XTTokenSemicolon)
            j++;
        if (j >= t.count || t[j].type != XTTokenLBrace)
            continue;
        NSInteger depth = 0;
        for (; j < t.count; j++)
            {
            if (t[j].type == XTTokenLBrace)
                depth++;
            else if (t[j].type == XTTokenRBrace && --depth == 0)
                return j;
            }
        }
    return NSNotFound;
    }

/****************************************************************************\
|* Tensor's bridge to the tensor classes, as methods of class Tensor:
|* `static Tensor* of(C t)` for each class in `ofNames`, a Tensor over t's
|* storage with its shapes and strides, and `C __as<C>(void)` for each in
|* `asNames`, which checks the element type and rank (Tensor.__as stops the
|* program otherwise) and gives a C over the same storage. An mx class
|* carries its scales' offset and strides too. The port writes the same text.
\****************************************************************************/
static NSString* XTTensorBridgeSource(NSArray<NSString*>* ofNames, NSArray<NSString*>* asNames)
    {
    NSMutableString* s = [NSMutableString string];
    for (NSUInteger pass = 0; pass < 2; pass++)
        for (NSString* nm in pass == 0 ? ofNames : asNames)
            {
            NSString* elem = XTTensorNameElem(nm);
            NSString* cname = [elem stringByReplacingOccurrencesOfString:@"$" withString:@"_"];
            NSString* spell = XTTensorElemSource(elem);
            NSUInteger rank = XTTensorNameRank(nm);
            BOOL mx = [nm hasPrefix:@"__tensor_mx_"];
            NSString* from = pass == 0 ? @"t." : @"";
            NSString* to = pass == 0 ? @"r." : @"v.";
            if (pass == 0)
                [s appendFormat:@"static Tensor* of(%@ t)\n{\nTensor* r = Tensor.__wrap(t._storage, t._offset, %lu, \"%@\", "
                                @"\"%@\");\n",
                                nm, (unsigned long)rank, cname, spell];
            else
                [s appendFormat:@"%@ __as%@(void)\n{\n__as(\"%@\", %lu, \"%@\");\n%@ v;\nv._storage = _storage;\n"
                                @"v._offset = _offset;\n",
                                nm, nm, cname, (unsigned long)rank, spell, nm];
            for (NSUInteger k = 0; k < rank; k++)
                [s appendFormat:@"%@_shape[%lu] = %@_shape[%lu];\n%@_stride[%lu] = %@_stride[%lu];\n", to, (unsigned long)k,
                                from, (unsigned long)k, to, (unsigned long)k, from, (unsigned long)k];
            if (mx)
                {
                [s appendFormat:@"%@_soffset = %@_soffset;\n", to, from];
                for (NSUInteger k = 0; k < rank; k++)
                    [s appendFormat:@"%@_sstride[%lu] = %@_sstride[%lu];\n", to, (unsigned long)k, from, (unsigned long)k];
                }
            [s appendString:pass == 0 ? @"return r;\n}\n" : @"return v;\n}\n"];
            }
    return s;
    }

/****************************************************************************\
|* `tensor < T , R >` becomes the one identifier `__tensor_<T>_<R>` (a pack's
|* `$` written `_`), so every place that reads a type reads a class name; the
|* class is written by tensorClassSource: below. `new tensor<T, R>(d0, …)`
|* becomes `__tensor_<T>_<R>_make(d0, …)`, which gives a zero-filled,
|* contiguous tensor by value, and must have R dimensions. Runs after the
|* packs are fused, so `tensor<f8:pack(e5m2), 2>` reads its element as one
|* token. Once the driver has imported TensorStorage.xc (tensorReady), the
|* classes' tokens join the end of the unit; before that each name is a class
|* marker, so the unit still parses.
\****************************************************************************/
- (void)fuseTensorTypes
    {
    NSMutableArray<XTToken*>* t = [self.tokens mutableCopy];
    NSMutableArray<NSString*>* names = [NSMutableArray array];
    // `x.as<T, R>()` (Tensor's view as a tensor<T, R>): the classes it names,
    // and where the first one is.
    NSMutableArray<NSString*>* asNames = [NSMutableArray array];
    XTSourceLocation* asAt = nil;
    NSUInteger n0 = t.count;
    [self fuseMxTypes:t];
    BOOL changed = t.count != n0;
    NSUInteger n = t.count;
    for (NSUInteger i = 0; i + 2 < n; i++)
        {
        XTToken* tk = t[i];
        BOOL isAs = tk.type == XTTokenIdentifier && [tk.value isEqualToString:@"as"] && i > 0 &&
                    t[i - 1].type == XTTokenDot && t[i + 1].type == XTTokenLess;
        if (!isAs && (tk.type != XTTokenIdentifier || ![tk.value isEqualToString:@"tensor"] || t[i + 1].type != XTTokenLess))
            continue;
        XTToken* e = t[i + 2];
        NSString* en = XTTensorElemNameOrMx(e);
        BOOL meant = (i + 3 < n && t[i + 3].type == XTTokenComma) || e.isTypeKeyword ||
                     (en && XTTensorElemBits(en) > 0);
        if (!meant)
            continue;
        if (!(i + 5 < n && t[i + 3].type == XTTokenComma && t[i + 4].type == XTTokenIntLiteral &&
              t[i + 5].type == XTTokenGreater))
            {
            [self.diagnostics emitError:isAs ? @"as<T, R>() names an element type T and a rank R from 1 to 8, as in "
                                               @"t.as<f32, 2>()"
                                             : @"a tensor type is written tensor<T, R>: an element type T and a rank R from "
                                               @"1 to 8, as in tensor<f32, 2>"
                                     at:tk.location];
            continue;
            }
        NSUInteger bits = en ? XTTensorElemBits(en) : 0;
        if (bits == 0)
            {
            [self.diagnostics emitError:[NSString stringWithFormat:@"a tensor's elements are integers, bool, f64, f32, f16, bf16, "
                                                                   @"f8, f4 or a pack of these, not '%@'; hold class or "
                                                                   @"struct values in an array",
                                                                   e.value]
                                     at:e.location];
            en = @"u8";
            }
        NSString* rv = t[i + 4].value;
        BOOL digits = rv.length > 0;
        for (NSUInteger k = 0; k < rv.length; k++)
            if ([rv characterAtIndex:k] < '0' || [rv characterAtIndex:k] > '9')
                digits = NO;
        NSInteger rank = digits && rv.length < 4 ? rv.integerValue : 0;
        if (rank < 1 || rank > 8)
            {
            [self.diagnostics emitError:[NSString stringWithFormat:@"a tensor's rank is an integer from 1 to 8, not '%@'", rv]
                                     at:t[i + 4].location];
            rank = 1;
            }
        // An mx element's axis: the last dimension's is the default, written
        // or not; another must be a dimension of the tensor.
        NSString* me = nil;
        NSInteger mb = 0, max = -1;
        if (XTMxParts(en, &me, &mb, &max) && max >= 0)
            {
            if (max >= rank)
                [self.diagnostics emitError:[NSString stringWithFormat:@"the blocked axis of a tensor of rank %ld is a dimension "
                                                                       @"from 0 to %ld, not %ld",
                                                                       (long)rank, (long)(rank - 1), (long)max]
                                         at:e.location];
            if (max >= rank - 1)
                en = XTMxElemName(me, mb, -1);
            }
        // R x C tiles cover the last two dimensions.
        NSInteger tr = 0, tc = 0, tsc = 0;
        if (XTMxTileParts(en, nil, &tr, &tc, &tsc) && rank < 2)
            [self.diagnostics emitError:[NSString stringWithFormat:@"%@ tiles a tensor's last two dimensions, so the tensor's rank "
                                                                   @"is 2 or more, not %ld",
                                                                   XTMxSpelling(en), (long)rank]
                                     at:e.location];
        NSString* name = [NSString stringWithFormat:@"__tensor_%@_%ld",
                                                    [en stringByReplacingOccurrencesOfString:@"$" withString:@"_"], (long)rank];
        if (![names containsObject:name])
            [names addObject:name];
        if (isAs)
            {
            if (![asNames containsObject:name])
                [asNames addObject:name];
            if (!asAt)
                asAt = tk.location;
            }
        XTToken* fused = [[XTToken alloc] initWithType:XTTokenIdentifier value:isAs ? [@"__as" stringByAppendingString:name] : name
                                              location:tk.location];
        [t replaceObjectsInRange:NSMakeRange(i, 6) withObjectsFromArray:@[ fused ]];
        n = t.count;
        changed = YES;
        }
    // An mx format outside a tensor type.
    if ([self refuseLooseMx:t])
        changed = YES;
    // `new tensor<T, R>(d0, …)`: the class's _make function, with R dimensions.
    for (NSUInteger i = 0; i + 2 < n; i++)
        {
        if (t[i].type != XTTokenNew || t[i + 1].type != XTTokenIdentifier || ![t[i + 1].value hasPrefix:@"__tensor_"] ||
            t[i + 2].type != XTTokenLParen)
            continue;
        NSString* name = t[i + 1].value;
        NSInteger rank = [name substringFromIndex:name.length - 1].integerValue;
        NSInteger depth = 0;
        NSUInteger commas = 0;
        BOOL any = NO;
        for (NSUInteger j = i + 2; j < n; j++)
            {
            XTTokenType ty = t[j].type;
            if (ty == XTTokenLParen || ty == XTTokenLBracket || ty == XTTokenLBrace)
                depth++;
            else if (ty == XTTokenRParen || ty == XTTokenRBracket || ty == XTTokenRBrace)
                depth--;
            if (depth == 0)
                break;
            if (j > i + 2)
                any = YES;
            if (depth == 1 && ty == XTTokenComma)
                commas++;
            }
        NSInteger given = any ? (NSInteger)commas + 1 : 0;
        if (given != rank)
            {
            NSMutableString* dims = [NSMutableString string];
            for (NSInteger k = 0; k < rank; k++)
                [dims appendFormat:@"%@d%ld", k ? @", " : @"", (long)k];
            NSString* sp = XTTensorSpelling(name);
            [self.diagnostics emitError:[NSString stringWithFormat:@"new %@ takes %ld dimension%@, one for each index, as in "
                                                                   @"new %@(%@)",
                                                                   sp, (long)rank, rank == 1 ? @"" : @"s", sp, dims]
                                     at:t[i].location];
            }
        XTSourceLocation* loc = t[i].location;
        [t replaceObjectsInRange:NSMakeRange(i, 2)
            withObjectsFromArray:@[ [[XTToken alloc] initWithType:XTTokenIdentifier
                                                            value:[name stringByAppendingString:@"_make"]
                                                         location:loc] ]];
        n = t.count;
        changed = YES;
        }
    // A struct copies its bytes and counts no references, so it cannot hold a
    // tensor value (a pointer to one is a plain pointer).
    for (NSUInteger i = 0; i + 1 < n; i++)
        {
        if (t[i].type != XTTokenStruct)
            continue;
        NSUInteger j = i + 1;
        while (j < n && t[j].type != XTTokenLBrace && t[j].type != XTTokenSemicolon && t[j].type != XTTokenLParen &&
               t[j].type != XTTokenRBrace)
            j++;
        if (j >= n || t[j].type != XTTokenLBrace)
            continue;
        NSInteger depth = 0;
        for (; j < n; j++)
            {
            if (t[j].type == XTTokenLBrace)
                depth++;
            else if (t[j].type == XTTokenRBrace && --depth == 0)
                break;
            else if (depth == 1 && t[j].type == XTTokenIdentifier && [t[j].value hasPrefix:@"__tensor_"] &&
                     !(j + 1 < n && t[j + 1].type == XTTokenStar))
                [self.diagnostics emitError:[NSString stringWithFormat:@"a struct cannot hold a %@: a struct's copy counts no "
                                                                       @"references to the tensor's storage; hold it in a class",
                                                                       XTTensorSpelling(t[j].value)]
                                         at:t[j].location];
            }
        }
    for (NSString* nm in self.importedTensorNames ?: @[])
        if (![names containsObject:nm])
            [names addObject:nm];
    // The classes the kernels of the unit's tensor expressions use (a
    // comparison's tensor<bool, R> may be named nowhere else).
    for (NSString* sig in self.tensorKernels ?: @[])
        for (NSString* nm in [XTParser tensorKernelClasses:sig])
            if (![names containsObject:nm])
                [names addObject:nm];
    // A matrix product with a block-scaled operand multiplies the operand's
    // f32 conversion (sema): a unit with a rank-2 mx class and a call
    // `x.matmul(…)` has tensor<f32, 2>.
    BOOL mxMatrix = NO;
    for (NSString* nm in names)
        if ([nm hasPrefix:@"__tensor_mx_"] && [nm hasSuffix:@"_2"])
            mxMatrix = YES;
    for (NSUInteger i = 0; mxMatrix && i + 2 < t.count; i++)
        if (t[i].type == XTTokenDot && t[i + 1].type == XTTokenIdentifier && [t[i + 1].value isEqualToString:@"matmul"] &&
            t[i + 2].type == XTTokenLParen)
            {
            if (![names containsObject:@"__tensor_f32_2"])
                [names addObject:@"__tensor_f32_2"];
            break;
            }
    // A matrix product of int8 or bf16 tensors has an i32 or f32 result
    // (#154): a unit with tensor<i8|u8, 2> (tensor<bf16, 2>) and a call
    // `x.matmul(…)` has tensor<i32, 2> (tensor<f32, 2>). As the port.
    BOOL mmTok = NO;
    for (NSUInteger i = 0; i + 2 < t.count && !mmTok; i++)
        if (t[i].type == XTTokenDot && t[i + 1].type == XTTokenIdentifier && [t[i + 1].value isEqualToString:@"matmul"] &&
            t[i + 2].type == XTTokenLParen)
            mmTok = YES;
    if (mmTok && ([names containsObject:@"__tensor_i8_2"] || [names containsObject:@"__tensor_u8_2"]) &&
        ![names containsObject:@"__tensor_i32_2"])
        [names addObject:@"__tensor_i32_2"];
    if (mmTok && [names containsObject:@"__tensor_bf16_2"] && ![names containsObject:@"__tensor_f32_2"])
        [names addObject:@"__tensor_f32_2"];
    // transpose() and permute(…) move an mx tensor's blocked dimension with
    // its blocks: the classes blocked along the others join the unit.
    NSUInteger mxViews = 0;
    for (NSUInteger i = 0; i + 2 < t.count; i++)
        if (t[i].type == XTTokenDot && t[i + 1].type == XTTokenIdentifier && t[i + 2].type == XTTokenLParen)
            {
            if ([t[i + 1].value isEqualToString:@"transpose"])
                mxViews |= 4;
            if ([t[i + 1].value isEqualToString:@"permute"])
                mxViews |= 8;
            }
    for (NSUInteger q = 0; mxViews && q < names.count; q++)
        {
        NSString* nm = names[q];
        NSString* e = nil;
        NSInteger B = 0, A = 0, R = 0;
        if (!XTMxClass(nm, &e, &B, &A, &R))
            continue;
        for (NSInteger k = 0; k < R; k++)
            {
            if (!(mxViews & 8) && !((mxViews & 4) && R == 2))
                continue;
            NSString* c = XTMxAxisClass(nm, k);
            if (![names containsObject:c])
                [names addObject:c];
            }
        }
    // The views the unit takes: its slice patterns, and the ranks it views,
    // reshapes and broadcasts to. Each class gets the methods for them, and
    // the classes of their results join the unit.
    NSMutableArray<NSString*>* patterns = [NSMutableArray array];
    NSMutableIndexSet* shapeRanks = [NSMutableIndexSet indexSet];
    NSMutableIndexSet* bcastRanks = [NSMutableIndexSet indexSet];
    if (names.count)
        {
        XTTensorViewUses(t, patterns, shapeRanks, bcastRanks);
        XTTensorCloseNames(names, patterns, shapeRanks, bcastRanks);
        }
    self.blkState[@"tensorNames"] = names;
    if (names.count && self.tensorReady)
        {
        // A call `x.matmul(…)`: the rank-2 f32 and f64 classes get the
        // methods, computing once sema has asked for their kernels.
        BOOL mmCalled = NO;
        for (NSUInteger i = 0; i + 2 < t.count && !mmCalled; i++)
            if (t[i].type == XTTokenDot && t[i + 1].type == XTTokenIdentifier && [t[i + 1].value isEqualToString:@"matmul"] &&
                t[i + 2].type == XTTokenLParen)
                mmCalled = YES;
        NSMutableString* src = [NSMutableString string];
        gMmNames = names;
        gMmKernels = self.tensorKernels;
        for (NSString* nm in names)
            {
            NSUInteger mm = 0;
            if (mmCalled && ([nm isEqualToString:@"__tensor_f32_2"] || [nm isEqualToString:@"__tensor_f64_2"]))
                mm = [self.tensorKernels containsObject:[@"mm:" stringByAppendingString:[nm substringWithRange:NSMakeRange(9, 3)]]]
                         ? 2 : 1;
            // int8 and bf16 products (#154): each method is real once sema
            // has asked for its pair's kernel (XTTensorMatmulPairSource).
            if (mmCalled && mm == 0 &&
                ([nm isEqualToString:@"__tensor_i8_2"] || [nm isEqualToString:@"__tensor_u8_2"] ||
                 [nm isEqualToString:@"__tensor_i32_2"] || [nm isEqualToString:@"__tensor_bf16_2"]))
                mm = 1;
            if ([nm hasPrefix:@"__tensor_mx_"])
                mm = mxViews;
            NSString* c = [XTParser tensorClassSource:nm patterns:patterns shapeRanks:shapeRanks bcastRanks:bcastRanks matmul:mm];
            if (c)
                [src appendString:c];
            }
        for (NSString* sig in self.tensorKernels ?: @[])
            [src appendString:[XTParser tensorKernelSource:sig goal:self.goalDefault]];
        // Tensor's bridge (Tensor.xc): `Tensor.of(x)` for each class, when
        // the unit calls it, and `x.as<T, R>()` for each class it names, as
        // methods of class Tensor. They are written first, inside a class of
        // their own, and their tokens moved into Tensor's body.
        BOOL ofUsed = NO;
        for (NSUInteger i = 0; i + 3 < t.count && !ofUsed; i++)
            if (t[i].type == XTTokenIdentifier && [t[i].value isEqualToString:@"Tensor"] && t[i + 1].type == XTTokenDot &&
                t[i + 2].type == XTTokenIdentifier && [t[i + 2].value isEqualToString:@"of"] && t[i + 3].type == XTTokenLParen)
                ofUsed = YES;
        NSUInteger tensorEnd = XTTensorClassEnd(t);
        NSString* bridge = XTTensorBridgeSource(ofUsed ? names : @[], asNames);
        if (asNames.count && tensorEnd == NSNotFound)
            [self.diagnostics emitError:@"as<T, R>() is a method of Tensor, which this unit does not import: "
                                        @"#import \"Tensor.xc\""
                                     at:asAt];
        BOOL bridged = bridge.length && tensorEnd != NSNotFound;
        if (bridged)
            [src insertString:[NSString stringWithFormat:@"class __tensor_bridge\n{\n%@}\n", bridge] atIndex:0];
        XTLexer* lexer = [[XTLexer alloc] initWithSource:src filename:@"<tensor>" diagnostics:self.diagnostics];
        NSMutableArray<XTToken*>* toks = [[lexer tokenise] mutableCopy];
        if (toks.count && toks.lastObject.type == XTTokenEOF)
            [toks removeLastObject];
        if (bridged)
            {
            NSUInteger close = 2;
            NSInteger depth = 0;
            for (; close < toks.count; close++)
                {
                if (toks[close].type == XTTokenLBrace)
                    depth++;
                else if (toks[close].type == XTTokenRBrace && --depth == 0)
                    break;
                }
            NSArray<XTToken*>* inner = [toks subarrayWithRange:NSMakeRange(3, close - 3)];
            [toks removeObjectsInRange:NSMakeRange(0, close + 1)];
            [t replaceObjectsInRange:NSMakeRange(tensorEnd, 0) withObjectsFromArray:inner];
            }
        NSUInteger at = (t.count && t.lastObject.type == XTTokenEOF) ? t.count - 1 : t.count;
        [t replaceObjectsInRange:NSMakeRange(at, 0) withObjectsFromArray:toks];
        self.tokens = t;
        // The classes spell their element types as the source does.
        [self fusePackSuffixes];
        return;
        }
    if (changed)
        self.tokens = t;
    for (NSString* nm in names)
        if (![self.typeTable typeForName:nm])
            [self.typeTable registerType:[[XTType alloc] initWithKind:XTTypeKindClass displayName:nm] forName:nm];
    }

// For a par block's guard (parTensorGuardFor): does the view repeat an
// element, and has another the same layout? As the port.
static NSString* XTTensorGuardSource(NSString* name, NSInteger rank)
    {
    NSMutableString* s = [NSMutableString stringWithString:@"bool __repeats(void)\n{\n"];
    NSMutableString* like = [NSMutableString stringWithString:@"u._offset == _offset"];
    for (NSInteger k = 0; k < rank; k++)
        {
        [s appendFormat:@"if (_stride[%ld] == 0 && _shape[%ld] > 1)\nreturn true;\n", (long)k, (long)k];
        [like appendFormat:@" && u._stride[%ld] == _stride[%ld]", (long)k, (long)k];
        }
    [s appendFormat:@"return false;\n}\nbool __like(%@ u)\n{\nreturn %@;\n}\n", name, like];
    return s;
    }

// The members every tensor class has: shape(k), stride(k), offset, rank,
// count and isContiguous. As the port.
static NSString* XTTensorMembersSource(NSInteger rank, NSString* count)
    {
    NSMutableString* s = [NSMutableString string];
    [s appendString:@"u64 shape(u64 k)\n{\nreturn _shape[k];\n}\n"];
    [s appendString:@"u64 stride(u64 k)\n{\nreturn _stride[k];\n}\n"];
    [s appendString:@"u64 offset(void)\n{\nreturn _offset;\n}\n"];
    [s appendFormat:@"u64 rank(void)\n{\nreturn %ld;\n}\n", (long)rank];
    [s appendFormat:@"u64 count(void)\n{\nreturn %@;\n}\n", count];
    [s appendString:@"bool isContiguous(void)\n{\nu64 want = 1;\n"];
    for (NSInteger k = rank - 1; k >= 0; k--)
        [s appendFormat:@"if (_shape[%ld] != 1 && _stride[%ld] != want)\nreturn false;\nwant = want * _shape[%ld];\n",
                        (long)k, (long)k, (long)k];
    [s appendString:@"return true;\n}\n"];
    return s;
    }

/****************************************************************************\
|* A tensor class's views, each a new header over the same storage, never a
|* copy (but copy() and a reshape() the strides cannot express): a method
|* for each slice pattern of the class's rank (an index operator, so `t[a..b,
|* i]` is a call of it), transpose() for rank 2, permute(…), copy(), and
|* view(…), reshape(…) and broadcast(…) for each rank the unit asks for.
|* `elem` is the element type as an array of it is written (`f4[]` for f4);
|* `count` the product of the shapes. The port writes the same text.
\****************************************************************************/
static NSString* XTTensorViewSource(NSString* name, NSInteger rank, NSUInteger bits, NSString* elem, NSString* count,
                                    NSArray<NSString*>* patterns, NSIndexSet* shapeRanks, NSIndexSet* bcastRanks)
    {
    NSString* pre = [name substringToIndex:name.length - 1];
    BOOL f4 = [elem isEqualToString:@"f4[]"];
    NSMutableString* s = [NSMutableString string];
    for (NSString* p in patterns)
        {
        NSUInteger r = XTTensorPatternRank(p);
        if ((NSInteger)p.length != rank || r == 0)
            continue;
        NSString* res = [NSString stringWithFormat:@"%@%lu", pre, (unsigned long)r];
        NSMutableString* params = [NSMutableString string];
        NSMutableString* annot = [NSMutableString string];
        NSMutableString* off = [NSMutableString stringWithString:@"_offset"];
        NSMutableString* body = [NSMutableString string];
        NSUInteger j = 0;
        for (NSUInteger k = 0; k < p.length; k++)
            {
            unichar c = [p characterAtIndex:k];
            BOOL lo = c == 'r' || c == 'R' || c == 'f';
            BOOL hi = c == 'r' || c == 'R' || c == 't' || c == 'T';
            if (k)
                [annot appendString:@", "];
            if (c == 'i')
                {
                [params appendFormat:@"%@u64 i%lu", params.length ? @", " : @"", (unsigned long)k];
                [annot appendFormat:@"i%lu", (unsigned long)k];
                [off appendFormat:@" + i%lu * _stride[%lu]", (unsigned long)k, (unsigned long)k];
                continue;
                }
            if (lo)
                {
                [params appendFormat:@"%@u64 s%lu", params.length ? @", " : @"", (unsigned long)k];
                [off appendFormat:@" + s%lu * _stride[%lu]", (unsigned long)k, (unsigned long)k];
                }
            if (hi)
                [params appendFormat:@"%@u64 e%lu", params.length ? @", " : @"", (unsigned long)k];
            NSString* dots = (c == 'R' || c == 'T') ? @"..." : @"..";
            [annot appendFormat:@"%@%@%@", lo ? [NSString stringWithFormat:@"s%lu", (unsigned long)k] : @"", dots,
                                hi ? [NSString stringWithFormat:@"e%lu", (unsigned long)k] : @""];
            NSString* end = hi ? [NSString stringWithFormat:@"e%lu%@", (unsigned long)k, (c == 'R' || c == 'T') ? @" + 1" : @""]
                               : [NSString stringWithFormat:@"_shape[%lu]", (unsigned long)k];
            if (lo)
                [body appendFormat:@"v._shape[%lu] = %@ - s%lu;\n", (unsigned long)j, end, (unsigned long)k];
            else
                [body appendFormat:@"v._shape[%lu] = %@;\n", (unsigned long)j, end];
            [body appendFormat:@"v._stride[%lu] = _stride[%lu];\n", (unsigned long)j, (unsigned long)k];
            j++;
            }
        [s appendFormat:@"%@ __slice_%@(%@) :operator(self[%@])\n{\n%@ v;\nv._storage = _storage;\nv._offset = %@;\n%@return v;\n}\n",
                        res, p, params.length ? params : @"void", annot, res, off, body];
        }
    if (rank == 2)
        [s appendFormat:@"%@ transpose(void)\n{\n%@ v;\nv._storage = _storage;\nv._offset = _offset;\nv._shape[0] = _shape[1];\n"
                        @"v._shape[1] = _shape[0];\nv._stride[0] = _stride[1];\nv._stride[1] = _stride[0];\nreturn v;\n}\n",
                        name, name];
    NSMutableString* pp = [NSMutableString string];
    NSMutableString* pb = [NSMutableString string];
    for (NSInteger k = 0; k < rank; k++)
        {
        [pp appendFormat:@"%@u64 p%ld", k ? @", " : @"", (long)k];
        [pb appendFormat:@"v._shape[%ld] = _shape[p%ld];\nv._stride[%ld] = _stride[p%ld];\n", (long)k, (long)k, (long)k, (long)k];
        }
    [s appendFormat:@"%@ permute(%@)\n{\n%@ v;\nv._storage = _storage;\nv._offset = _offset;\n%@return v;\n}\n", name, pp, name, pb];
    [s appendString:XTTensorGuardSource(name, rank)];
    // copy(): a contiguous storage of its own, element by element.
    [s appendFormat:@"%@ copy(void)\n{\n%@ c;\nc._offset = 0;\n", name, name];
    for (NSInteger k = 0; k < rank; k++)
        [s appendFormat:@"c._shape[%ld] = _shape[%ld];\n", (long)k, (long)k];
    [s appendFormat:@"c._stride[%ld] = 1;\n", (long)(rank - 1)];
    for (NSInteger k = rank - 2; k >= 0; k--)
        [s appendFormat:@"c._stride[%ld] = c._stride[%ld] * _shape[%ld];\n", (long)k, (long)(k + 1), (long)(k + 1)];
    [s appendFormat:@"c._storage = TensorStorage.alloc(%@, %lu);\n", count, (unsigned long)bits];
    if (f4)
        [s appendString:@"f4[] p = (f4[])_storage.data;\nf4[] q = (f4[])c._storage.data;\n"];
    else
        [s appendFormat:@"%@* p = (%@*)_storage.data;\n%@* q = (%@*)c._storage.data;\n", elem, elem, elem, elem];
    [s appendString:@"u64 at = 0;\n"];
    NSMutableString* flat = [NSMutableString stringWithString:@"_offset"];
    for (NSInteger k = 0; k < rank; k++)
        {
        [s appendFormat:@"for (u64 i%ld = 0; i%ld < _shape[%ld]; i%ld++)\n", (long)k, (long)k, (long)k, (long)k];
        [flat appendFormat:@" + i%ld * _stride[%ld]", (long)k, (long)k];
        }
    [s appendFormat:@"{\nq[at] = p[%@];\nat++;\n}\nreturn c;\n}\n", flat];
    // broadcast(…): the shapes line up from the last; a dimension of size 1
    // and each new leading one repeat with stride 0.
    for (NSUInteger m = (NSUInteger)rank; m <= 8; m++)
        {
        if (![bcastRanks containsIndex:m])
            continue;
        NSString* res = [NSString stringWithFormat:@"%@%lu", pre, (unsigned long)m];
        NSMutableString* ps = [NSMutableString string];
        for (NSUInteger j = 0; j < m; j++)
            [ps appendFormat:@"%@u64 d%lu", j ? @", " : @"", (unsigned long)j];
        [s appendFormat:@"%@ broadcast(%@)\n{\n%@ v;\nv._storage = _storage;\nv._offset = _offset;\n", res, ps, res];
        NSUInteger lead = m - (NSUInteger)rank;
        for (NSUInteger j = 0; j < m; j++)
            [s appendFormat:@"v._shape[%lu] = d%lu;\n", (unsigned long)j, (unsigned long)j];
        for (NSUInteger j = 0; j < lead; j++)
            [s appendFormat:@"v._stride[%lu] = 0;\n", (unsigned long)j];
        for (NSInteger k = 0; k < rank; k++)
            {
            NSUInteger j = lead + (NSUInteger)k;
            [s appendFormat:@"if (_shape[%ld] == d%lu)\nv._stride[%lu] = _stride[%ld];\nelse if (_shape[%ld] == 1)\n"
                            @"v._stride[%lu] = 0;\nelse\n_xt_tensor_fail_broadcast(%ld, _shape[%ld], d%lu);\n",
                            (long)k, (unsigned long)j, (unsigned long)j, (long)k, (long)k, (unsigned long)j, (long)k, (long)k,
                            (unsigned long)j];
            }
        [s appendString:@"return v;\n}\n"];
        }
    // view(…) gives a new shape over the same elements when the strides can
    // express it (_xt_tensor_strides), and stops the program otherwise;
    // reshape(…) copies then.
    for (NSUInteger m = 1; m <= 8; m++)
        {
        if (![shapeRanks containsIndex:m])
            continue;
        NSString* res = [NSString stringWithFormat:@"%@%lu", pre, (unsigned long)m];
        NSMutableString* ps = [NSMutableString string];
        NSMutableString* args = [NSMutableString string];
        NSMutableString* prod = [NSMutableString string];
        NSMutableString* fill = [NSMutableString stringWithFormat:@"u64 ns[%lu];\nu64 nt[%lu];\n", (unsigned long)m,
                                                                  (unsigned long)m];
        for (NSUInteger j = 0; j < m; j++)
            {
            [ps appendFormat:@"%@u64 d%lu", j ? @", " : @"", (unsigned long)j];
            [args appendFormat:@"%@d%lu", j ? @", " : @"", (unsigned long)j];
            [prod appendFormat:@"%@d%lu", j ? @" * " : @"", (unsigned long)j];
            [fill appendFormat:@"ns[%lu] = d%lu;\n", (unsigned long)j, (unsigned long)j];
            }
        NSString* strides = [NSString stringWithFormat:@"_xt_tensor_strides(&_shape[0], &_stride[0], %ld, &ns[0], &nt[0], %lu)",
                                                       (long)rank, (unsigned long)m];
        [s appendFormat:@"%@ view(%@)\n{\n%@if (%@ != %@)\n_xt_tensor_fail_count(\"view\", %@, %@);\nif (!%@)\n"
                        @"_xt_tensor_fail_view();\n%@ v;\nv._storage = _storage;\nv._offset = _offset;\n",
                        res, ps, fill, prod, count, count, prod, strides, res];
        for (NSUInteger j = 0; j < m; j++)
            [s appendFormat:@"v._shape[%lu] = d%lu;\nv._stride[%lu] = nt[%lu];\n", (unsigned long)j, (unsigned long)j,
                            (unsigned long)j, (unsigned long)j];
        [s appendString:@"return v;\n}\n"];
        [s appendFormat:@"%@ reshape(%@)\n{\n%@if (%@ != %@)\n_xt_tensor_fail_count(\"reshape\", %@, %@);\nif (%@)\n"
                        @"return self.view(%@);\n%@ c = self.copy();\nreturn c.view(%@);\n}\n",
                        res, ps, fill, prod, count, count, prod, strides, args, name, args];
        }
    return s;
    }

/****************************************************************************\
|* matmul on a tensor<f32, 2> or tensor<f64, 2> (`elem`), in a unit whose
|* tokens call it: `a.matmul(b)` makes the product, a new m x n tensor, and
|* `c.matmul(a, b)` writes it into c. `real` once sema has asked for the
|* product's kernel (`mm:<elem>`, tensorKernelSource:goal:), which the
|* methods call with each tensor's storage, offset and strides; before
|* that, methods of the same shape that compute nothing, so the call is
|* typed and the kernel asked for. A destination over an operand's storage,
|* or one that repeats an element, takes the product through a new tensor.
|* The port writes the same text.
\****************************************************************************/
/****************************************************************************\
|* The int8 and bf16 matrix products (#154) of tensor<E, 2>: tensor<i8|u8,
|* 2>.matmul(b) into a new tensor<i32, 2> for each operand class the unit has,
|* tensor<i32, 2>.matmul(a, b) for each pair, tensor<bf16, 2>.matmul(b) into
|* a new tensor<f32, 2>, and tensor<f32, 2>.matmul(a, b) of bf16 operands.
|* Each calls `__tmm_<pair>` once sema has asked for it (`mm:<pair>`), and is
|* a placeholder before then. The port writes the same text.
\****************************************************************************/
static NSArray<NSString*>* gMmNames;
static id gMmKernels;
static NSString* XTKPairName(NSString* ea, NSString* eb)
    {
    if ([ea isEqualToString:@"bf16"])
        return @"bf16";
    return [NSString stringWithFormat:@"%@%@", [ea isEqualToString:@"i8"] ? @"s8" : @"u8", [eb isEqualToString:@"i8"] ? @"s8" : @"u8"];
    }
static BOOL XTKPairReal(NSString* pair)
    {
    return gMmKernels && [gMmKernels containsObject:[@"mm:" stringByAppendingString:pair]];
    }
static NSString* XTKPairNew(NSString* R, NSString* eb, NSString* pair)
    {
    if (!XTKPairReal(pair))
        return [NSString stringWithFormat:@"%@ matmul(__tensor_%@_2 b)\n{\n%@ c;\nreturn c;\n}\n", R, eb, R];
    return [NSString stringWithFormat:@"%@ matmul(__tensor_%@_2 b)\n{\nif (_shape[1] != b._shape[0])\n"
                                      @"_xt_tensor_fail_matmul(_shape[0], _shape[1], b._shape[0], b._shape[1]);\n"
                                      @"%@ c = %@_make(_shape[0], b._shape[1]);\n"
                                      @"__tmm_%@(c._storage, 0, c._stride[0], 1, _storage, _offset, _stride[0], _stride[1], b._storage, b._offset, "
                                      @"b._stride[0], b._stride[1], _shape[0], b._shape[1], _shape[1]);\nreturn c;\n}\n",
                                      R, eb, R, R, pair];
    }
static NSString* XTKPairInto(NSString* ea, NSString* eb, NSString* pair)
    {
    if (!XTKPairReal(pair))
        return [NSString stringWithFormat:@"void matmul(__tensor_%@_2 a, __tensor_%@_2 b)\n{\n}\n", ea, eb];
    return [NSString stringWithFormat:@"void matmul(__tensor_%@_2 a, __tensor_%@_2 b)\n{\nif (a._shape[1] != b._shape[0])\n"
                                      @"_xt_tensor_fail_matmul(a._shape[0], a._shape[1], b._shape[0], b._shape[1]);\n"
                                      @"if (_shape[0] != a._shape[0] || _shape[1] != b._shape[1])\n"
                                      @"_xt_tensor_fail_matmul_into(_shape[0], _shape[1], a._shape[0], b._shape[1]);\n"
                                      @"__tmm_%@(_storage, _offset, _stride[0], _stride[1], a._storage, a._offset, a._stride[0], a._stride[1], "
                                      @"b._storage, b._offset, b._stride[0], b._stride[1], _shape[0], _shape[1], a._shape[1]);\n}\n",
                                      ea, eb, pair];
    }
static NSString* XTTensorMatmulPairSource(NSString* name, NSString* elem)
    {
    NSMutableString* s = [NSMutableString string];
    NSArray<NSString*>* nm = gMmNames;
    if (!nm)
        return s;
    // Only where the result's class is in the unit: a byte tensor that joined
    // it for another reason (an mx tensor's scales) has none. As the port.
    BOOL haveI32 = [nm containsObject:@"__tensor_i32_2"], haveF32 = [nm containsObject:@"__tensor_f32_2"];
    BOOL hasI8 = haveI32 && [nm containsObject:@"__tensor_i8_2"], hasU8 = haveI32 && [nm containsObject:@"__tensor_u8_2"];
    if ([elem isEqualToString:@"i8"] || [elem isEqualToString:@"u8"])
        {
        if (hasI8) [s appendString:XTKPairNew(@"__tensor_i32_2", @"i8", XTKPairName(elem, @"i8"))];
        if (hasU8) [s appendString:XTKPairNew(@"__tensor_i32_2", @"u8", XTKPairName(elem, @"u8"))];
        }
    else if ([elem isEqualToString:@"i32"])
        {
        if (hasI8) [s appendString:XTKPairInto(@"i8", @"i8", XTKPairName(@"i8", @"i8"))];
        if (hasI8 && hasU8) [s appendString:XTKPairInto(@"i8", @"u8", XTKPairName(@"i8", @"u8"))];
        if (hasI8 && hasU8) [s appendString:XTKPairInto(@"u8", @"i8", XTKPairName(@"u8", @"i8"))];
        if (hasU8) [s appendString:XTKPairInto(@"u8", @"u8", XTKPairName(@"u8", @"u8"))];
        }
    else if ([elem isEqualToString:@"bf16"] && haveF32)
        [s appendString:XTKPairNew(@"__tensor_f32_2", @"bf16", @"bf16")];
    else if ([elem isEqualToString:@"f32"] && [nm containsObject:@"__tensor_bf16_2"])
        [s appendString:XTKPairInto(@"bf16", @"bf16", @"bf16")];
    (void)name;
    return s;
    }

static NSString* XTTensorMatmulSource(NSString* name, NSString* elem, BOOL real)
    {
    NSMutableString* s = [NSMutableString string];
    if (!real)
        {
        [s appendFormat:@"%@ matmul(%@ b)\n{\n%@ c;\nreturn c;\n}\nvoid matmul(%@ a, %@ b)\n{\n}\n", name, name, name, name, name];
        return s;
        }
    [s appendFormat:@"%@ matmul(%@ b)\n{\nif (_shape[1] != b._shape[0])\n"
                    @"_xt_tensor_fail_matmul(_shape[0], _shape[1], b._shape[0], b._shape[1]);\n"
                    @"%@ c = %@_make(_shape[0], b._shape[1]);\n"
                    @"__tmm_%@(c._storage, 0, c._stride[0], 1, _storage, _offset, _stride[0], _stride[1], b._storage, b._offset, "
                    @"b._stride[0], b._stride[1], _shape[0], b._shape[1], _shape[1]);\nreturn c;\n}\n",
                    name, name, name, name, elem];
    [s appendFormat:@"void matmul(%@ a, %@ b)\n{\nif (a._shape[1] != b._shape[0])\n"
                    @"_xt_tensor_fail_matmul(a._shape[0], a._shape[1], b._shape[0], b._shape[1]);\n"
                    @"if (_shape[0] != a._shape[0] || _shape[1] != b._shape[1])\n"
                    @"_xt_tensor_fail_matmul_into(_shape[0], _shape[1], a._shape[0], b._shape[1]);\n"
                    @"if (_storage == a._storage || _storage == b._storage || self.__repeats())\n{\n%@ t = a.matmul(b);\n"
                    @"%@* p = (%@*)_storage.data;\n%@* q = (%@*)t._storage.data;\n"
                    @"for (u64 i = 0; i < _shape[0]; i++)\nfor (u64 j = 0; j < _shape[1]; j++)\n"
                    @"p[_offset + i * _stride[0] + j * _stride[1]] = q[i * _shape[1] + j];\nreturn;\n}\n"
                    @"__tmm_%@(_storage, _offset, _stride[0], _stride[1], a._storage, a._offset, a._stride[0], a._stride[1], "
                    @"b._storage, b._offset, b._stride[0], b._stride[1], _shape[0], _shape[1], a._shape[1]);\n}\n",
                    name, name, name, elem, elem, elem, elem, elem];
    return s;
    }

/****************************************************************************\
|* The class of a block-scaled tensor, `tensor<mx<E, B>, R>`: the header of
|* any tensor, then the scales' offset and strides (`_soffset`, `_sstride`,
|* counted in blocks along the blocked axis A). An element reads as E times
|* its block's scale, exactly; a write decodes its block, replaces the
|* element, and encodes the block again with a new scale (TensorStorage.xc's
|* _xt_mx_ routines). elements() and scales() are views of the two areas as
|* tensor<E, R> and tensor<u8, R>. A slice along A that starts and ends on
|* block boundaries is a view; any other is a copy into new blocks. The port
|* writes the same text.
\****************************************************************************/

// `<v>0, …, <v>R-1`, position `at` written `with`.
static NSString* XTMxList(NSString* v, NSInteger rank, NSInteger at, NSString* _Nullable with)
    {
    NSMutableString* s = [NSMutableString string];
    for (NSInteger k = 0; k < rank; k++)
        {
        if (k)
            [s appendString:@", "];
        if (k == at)
            [s appendString:with];
        else
            [s appendFormat:@"%@%ld", v, (long)k];
        }
    return s;
    }

// The shapes of `recv` (the class's own when nil): `recv._shape[0], …`.
static NSString* XTMxShapes(NSString* _Nullable recv, NSInteger rank)
    {
    NSMutableString* s = [NSMutableString string];
    for (NSInteger k = 0; k < rank; k++)
        [s appendFormat:@"%@%@%@_shape[%ld]", k ? @", " : @"", recv ?: @"", recv ? @"." : @"", (long)k];
    return s;
    }

// An element's flat index, `_offset + i0 * _stride[0] + …`, position `at`
// written `with`.
static NSString* XTMxFlat(NSInteger rank, NSInteger at, NSString* _Nullable with)
    {
    NSMutableString* s = [NSMutableString stringWithString:@"_offset"];
    for (NSInteger k = 0; k < rank; k++)
        {
        if (k == at)
            [s appendFormat:@" + %@ * _stride[%ld]", with, (long)k];
        else
            [s appendFormat:@" + i%ld * _stride[%ld]", (long)k, (long)k];
        }
    return s;
    }

// The flat index of an element's scale: its block along A (the index `a`
// there, divided by B).
static NSString* XTMxScaleFlat(NSInteger rank, NSInteger A, NSInteger B, NSString* a)
    {
    NSMutableString* s = [NSMutableString stringWithString:@"_soffset"];
    for (NSInteger k = 0; k < rank; k++)
        {
        if (k == A)
            [s appendFormat:@" + (%@ / %ld) * _sstride[%ld]", a, (long)B, (long)k];
        else
            [s appendFormat:@" + i%ld * _sstride[%ld]", (long)k, (long)k];
        }
    return s;
    }

// The loops that fill the mx tensor `D` (rank, blocked axis A, block B)
// block by block: each block's values gathered into buf, `src` giving the
// value at j0, … (jq at A), then encoded.
static NSString* XTMxFill(NSString* D, NSInteger rank, NSInteger A, NSInteger B, NSString* src)
    {
    NSMutableString* s = [NSMutableString stringWithFormat:@"f64 buf[%ld];\n", (long)B];
    for (NSInteger k = 0; k < rank; k++)
        {
        if (k == A)
            [s appendFormat:@"for (u64 j%ld = 0; j%ld < %@._shape[%ld]; j%ld = j%ld + %ld)\n", (long)k, (long)k, D, (long)k,
                            (long)k, (long)k, (long)B];
        else
            [s appendFormat:@"for (u64 j%ld = 0; j%ld < %@._shape[%ld]; j%ld++)\n", (long)k, (long)k, D, (long)k, (long)k];
        }
    [s appendFormat:@"{\nu64 n = %@._shape[%ld] - j%ld;\nif (n > %ld)\nn = %ld;\nfor (u64 q = 0; q < n; q++)\n{\nu64 jq = j%ld + q;\n"
                    @"buf[q] = %@;\n}\n%@.__putBlock(&buf[0], n, %@);\n}\n",
                    D, (long)A, (long)A, (long)B, (long)B, (long)A, src, D, XTMxList(@"j", rank, -1, nil)];
    return s;
    }

// The blocked axis of an mx tensor class, its element type, block length
// and rank. NO for any other class.
static BOOL XTMxClass(NSString* name, NSString* _Nullable* _Nullable e, NSInteger* b, NSInteger* A, NSInteger* rank)
    {
    if (![name hasPrefix:@"__tensor_mx_"])
        return NO;
    NSInteger axis = -1;
    if (!XTMxParts(XTTensorNameElem(name), e, b, &axis))
        return NO;
    *rank = (NSInteger)XTTensorNameRank(name);
    *A = axis < 0 ? *rank - 1 : axis;
    return YES;
    }

// The slices of an mx tensor class, one for each pattern of its rank.
static NSString* XTTensorMxSlices(NSString* name, NSInteger rank, NSInteger A, NSInteger B, NSArray<NSString*>* patterns)
    {
    NSMutableString* s = [NSMutableString string];
    for (NSString* p in patterns)
        {
        NSInteger r = (NSInteger)XTTensorPatternRank(p);
        if ((NSInteger)p.length != rank || r == 0)
            continue;
        NSString* res = XTMxSliceResult(name, p);
        NSString* e2 = nil;
        NSInteger b2 = 0, A2 = 0, r2 = 0;
        XTMxClass(res, &e2, &b2, &A2, &r2);
        NSMutableString* params = [NSMutableString string];
        NSMutableString* annot = [NSMutableString string];
        NSMutableString* off = [NSMutableString stringWithString:@"_offset"];
        NSMutableString* soff = [NSMutableString stringWithString:@"_soffset"];
        NSMutableString* view = [NSMutableString string];
        NSMutableString* shapes = [NSMutableString string];
        NSMutableString* src = [NSMutableString string];
        NSString* lo = @"0";
        NSString* hi = [NSString stringWithFormat:@"_shape[%ld]", (long)A];
        NSInteger j = 0;
        for (NSInteger k = 0; k < rank; k++)
            {
            unichar c = [p characterAtIndex:(NSUInteger)k];
            BOOL hasLo = c == 'r' || c == 'R' || c == 'f';
            BOOL hasHi = c == 'r' || c == 'R' || c == 't' || c == 'T';
            if (k)
                {
                [annot appendString:@", "];
                [src appendString:@", "];
                }
            if (c == 'i')
                {
                [params appendFormat:@"%@u64 i%ld", params.length ? @", " : @"", (long)k];
                [annot appendFormat:@"i%ld", (long)k];
                [off appendFormat:@" + i%ld * _stride[%ld]", (long)k, (long)k];
                if (k != A)
                    [soff appendFormat:@" + i%ld * _sstride[%ld]", (long)k, (long)k];
                [src appendFormat:@"i%ld", (long)k];
                continue;
                }
            if (hasLo)
                {
                [params appendFormat:@"%@u64 s%ld", params.length ? @", " : @"", (long)k];
                [off appendFormat:@" + s%ld * _stride[%ld]", (long)k, (long)k];
                if (k != A)
                    [soff appendFormat:@" + s%ld * _sstride[%ld]", (long)k, (long)k];
                }
            if (hasHi)
                [params appendFormat:@"%@u64 e%ld", params.length ? @", " : @"", (long)k];
            NSString* dots = (c == 'R' || c == 'T') ? @"..." : @"..";
            [annot appendFormat:@"%@%@%@", hasLo ? [NSString stringWithFormat:@"s%ld", (long)k] : @"", dots,
                                hasHi ? [NSString stringWithFormat:@"e%ld", (long)k] : @""];
            NSString* end = hasHi ? [NSString stringWithFormat:@"e%ld%@", (long)k, (c == 'R' || c == 'T') ? @" + 1" : @""]
                                  : [NSString stringWithFormat:@"_shape[%ld]", (long)k];
            NSString* shape = hasLo ? [NSString stringWithFormat:@"%@ - s%ld", end, (long)k] : end;
            if (k == A)
                {
                if (hasLo)
                    lo = [NSString stringWithFormat:@"s%ld", (long)k];
                hi = end;
                }
            [view appendFormat:@"v._shape[%ld] = %@;\nv._stride[%ld] = _stride[%ld];\nv._sstride[%ld] = _sstride[%ld];\n", (long)j,
                               shape, (long)j, (long)k, (long)j, (long)k];
            [shapes appendFormat:@"%@%@", j ? @", " : @"", shape];
            NSString* jv = j == A2 ? @"jq" : [NSString stringWithFormat:@"j%ld", (long)j];
            if (hasLo)
                [src appendFormat:@"s%ld + %@", (long)k, jv];
            else
                [src appendString:jv];
            j++;
            }
        if ([p characterAtIndex:(NSUInteger)A] != 'i')
            {
            // The slice as an assignment's target: a view, or the program
            // stops (a write into a copy would be lost).
            [soff appendFormat:@" + (lo / %ld) * _sstride[%ld]", (long)B, (long)A];
            [s appendFormat:@"%@ __wslice_%@(%@)\n{\nu64 lo = %@;\nu64 hi = %@;\nif (lo %% %ld != 0 || (hi %% %ld != 0 && hi != _shape[%ld]))\n"
                            @"_xt_mx_fail_slice();\n%@ v;\nv._storage = _storage;\nv._offset = %@;\nv._soffset = %@;\n%@return v;\n}\n",
                            res, p, params.length ? params : @"void", lo, hi, (long)B, (long)B, (long)A, res, off, soff, view];
            }
        [s appendFormat:@"%@ __slice_%@(%@) :operator(self[%@])\n{\n", res, p, params.length ? params : @"void", annot];
        if ([p characterAtIndex:(NSUInteger)A] != 'i')
            [s appendFormat:@"u64 lo = %@;\nu64 hi = %@;\nif (lo %% %ld == 0 && (hi %% %ld == 0 || hi == _shape[%ld]))\n{\n%@ v;\n"
                            @"v._storage = _storage;\nv._offset = %@;\nv._soffset = %@;\n%@return v;\n}\n",
                            lo, hi, (long)B, (long)B, (long)A, res, off, soff, view];
        [s appendFormat:@"%@ c = %@_make(%@);\n", res, res, shapes];
        [s appendString:XTMxFill(@"c", r2, A2, b2, [NSString stringWithFormat:@"self.__getF64(%@)", src])];
        [s appendString:@"return c;\n}\n"];
        }
    return s;
    }

// The class of an mx tensor of `name`'s format and rank blocked along
// dimension a2 (its axis dropped from the name when a2 is the last).
static NSString* XTMxAxisClass(NSString* name, NSInteger a2)
    {
    NSString* e = nil;
    NSInteger B = 0, A = 0, R = 0;
    XTMxClass(name, &e, &B, &A, &R);
    NSString* e2 = XTMxElemName(e, B, a2 == R - 1 ? -1 : a2);
    return [NSString stringWithFormat:@"__tensor_%@_%ld", [e2 stringByReplacingOccurrencesOfString:@"$" withString:@"_"], (long)R];
    }

// The views of an mx tensor that move its blocked dimension with its blocks
// (`views`: 4 when the unit calls transpose(), 8 when it calls permute(…)):
// transpose() for rank 2, and for each dimension k `__permute<k>(…)`, the
// permutation that puts the blocked dimension at k (sema calls it for
// permute(…), whose constants say k). Each is the classes' header over the
// same storage with the elements' and the scales' shapes and strides
// permuted.
static NSString* XTTensorMxViews(NSString* name, NSInteger rank, NSUInteger views)
    {
    NSMutableString* s = [NSMutableString string];
    if ((views & 4) && rank == 2)
        {
        NSString* e = nil;
        NSInteger B = 0, A = 0, R = 0;
        XTMxClass(name, &e, &B, &A, &R);
        NSString* t = XTMxAxisClass(name, 1 - A);
        [s appendFormat:@"%@ transpose(void)\n{\n%@ v;\nv._storage = _storage;\nv._offset = _offset;\nv._soffset = _soffset;\n", t, t];
        [s appendString:@"v._shape[0] = _shape[1];\nv._shape[1] = _shape[0];\nv._stride[0] = _stride[1];\nv._stride[1] = _stride[0];\n"
                        @"v._sstride[0] = _sstride[1];\nv._sstride[1] = _sstride[0];\nreturn v;\n}\n"];
        }
    if (!(views & 8))
        return s;
    NSMutableString* pp = [NSMutableString string];
    NSMutableString* pb = [NSMutableString string];
    for (NSInteger k = 0; k < rank; k++)
        {
        [pp appendFormat:@"%@u64 p%ld", k ? @", " : @"", (long)k];
        [pb appendFormat:@"v._shape[%ld] = _shape[p%ld];\nv._stride[%ld] = _stride[p%ld];\nv._sstride[%ld] = _sstride[p%ld];\n", (long)k,
                         (long)k, (long)k, (long)k, (long)k, (long)k];
        }
    for (NSInteger k = 0; k < rank; k++)
        {
        NSString* t = XTMxAxisClass(name, k);
        [s appendFormat:@"%@ __permute%ld(%@)\n{\n%@ v;\nv._storage = _storage;\nv._offset = _offset;\nv._soffset = _soffset;\n%@return v;\n}\n",
                        t, (long)k, pp, t, pb];
        }
    return s;
    }

/****************************************************************************\
|* The class of a tile-scaled tensor, `tensor<mx<E, R x C, scale: S>, N>`:
|* the header of an mx tensor (its scales' offset and strides counted in
|* tiles along the last two dimensions). An element reads as E times its
|* tile's scale; a write decodes its tile, replaces the element, and encodes
|* the tile again with a new scale (TensorStorage.xc's _xt_mxt_ routines).
|* elements() and scales() are views of the two areas as tensor<E, N> and
|* tensor<u8, N> (e8m0) or tensor<S, N>. A slice keeps the last two
|* dimensions as ranges; one that starts and ends on tile boundaries there is
|* a view, any other a copy into new tiles. The port writes the same text.
\****************************************************************************/

// The flat index of an element's scale: its tile (indices `a` and `b` at
// the last two dimensions, divided by tr and tc).
static NSString* XTMxTileScaleFlat(NSInteger rank, NSInteger tr, NSInteger tc, NSString* a, NSString* b)
    {
    NSMutableString* s = [NSMutableString stringWithString:@"_soffset"];
    for (NSInteger k = 0; k < rank - 2; k++)
        [s appendFormat:@" + i%ld * _sstride[%ld]", (long)k, (long)k];
    [s appendFormat:@" + (%@ / %ld) * _sstride[%ld] + (%@ / %ld) * _sstride[%ld]", a, (long)tr, (long)(rank - 2), b, (long)tc,
                    (long)(rank - 1)];
    return s;
    }

// An element's flat index with the last two dimensions' indices `a` and `b`.
static NSString* XTMxTileFlat(NSInteger rank, NSString* a, NSString* b)
    {
    NSMutableString* s = [NSMutableString stringWithString:@"_offset"];
    for (NSInteger k = 0; k < rank - 2; k++)
        [s appendFormat:@" + i%ld * _stride[%ld]", (long)k, (long)k];
    [s appendFormat:@" + %@ * _stride[%ld] + %@ * _stride[%ld]", a, (long)(rank - 2), b, (long)(rank - 1)];
    return s;
    }

// The loops that fill the tile-scaled tensor `D` tile by tile: each tile's
// values gathered into buf, `src` giving the value at j0, …, jr, jc, then
// encoded.
static NSString* XTMxTileFill(NSString* D, NSInteger rank, NSInteger tr, NSInteger tc, NSString* src)
    {
    NSInteger a = rank - 2, b = rank - 1;
    NSMutableString* s = [NSMutableString stringWithFormat:@"f32* buf = new f32[%ld];\n", (long)(tr * tc)];
    for (NSInteger k = 0; k < a; k++)
        [s appendFormat:@"for (u64 j%ld = 0; j%ld < %@._shape[%ld]; j%ld++)\n", (long)k, (long)k, D, (long)k, (long)k];
    [s appendFormat:@"for (u64 j%ld = 0; j%ld < %@._shape[%ld]; j%ld = j%ld + %ld)\n", (long)a, (long)a, D, (long)a, (long)a, (long)a,
                    (long)tr];
    [s appendFormat:@"for (u64 j%ld = 0; j%ld < %@._shape[%ld]; j%ld = j%ld + %ld)\n", (long)b, (long)b, D, (long)b, (long)b, (long)b,
                    (long)tc];
    [s appendFormat:@"{\nu64 n0 = %@._shape[%ld] - j%ld;\nif (n0 > %ld)\nn0 = %ld;\nu64 n1 = %@._shape[%ld] - j%ld;\nif (n1 > %ld)\nn1 = %ld;\n",
                    D, (long)a, (long)a, (long)tr, (long)tr, D, (long)b, (long)b, (long)tc, (long)tc];
    [s appendFormat:@"for (u64 q0 = 0; q0 < n0; q0++)\nfor (u64 q1 = 0; q1 < n1; q1++)\n{\nu64 jr = j%ld + q0;\nu64 jc = j%ld + q1;\n"
                    @"buf[q0 * n1 + q1] = %@;\n}\n%@.__putBlock(buf, n0, n1, %@);\n}\ndelete buf;\n",
                    (long)a, (long)b, src, D, XTMxList(@"j", rank, -1, nil)];
    return s;
    }

// The slices of a tile-scaled tensor class, one for each pattern of its
// rank whose last two positions are ranges.
static NSString* XTTensorMxTileSlices(NSString* name, NSInteger rank, NSInteger tr, NSInteger tc, NSArray<NSString*>* patterns)
    {
    NSMutableString* s = [NSMutableString string];
    for (NSString* p in patterns)
        {
        NSInteger r = (NSInteger)XTTensorPatternRank(p);
        if ((NSInteger)p.length != rank || r == 0)
            continue;
        NSString* res = XTMxTileSliceResult(name, p);
        if (!res)
            continue;
        NSMutableString* params = [NSMutableString string];
        NSMutableString* annot = [NSMutableString string];
        NSMutableString* off = [NSMutableString stringWithString:@"_offset"];
        NSMutableString* soff = [NSMutableString stringWithString:@"_soffset"];
        NSMutableString* view = [NSMutableString string];
        NSMutableString* shapes = [NSMutableString string];
        NSMutableString* src = [NSMutableString string];
        NSString* lo[2] = { @"0", @"0" };
        NSString* hi[2] = { @"", @"" };
        NSInteger j = 0;
        for (NSInteger k = 0; k < rank; k++)
            {
            unichar c = [p characterAtIndex:(NSUInteger)k];
            BOOL hasLo = c == 'r' || c == 'R' || c == 'f';
            BOOL hasHi = c == 'r' || c == 'R' || c == 't' || c == 'T';
            BOOL tiled = k >= rank - 2;
            if (k)
                {
                [annot appendString:@", "];
                [src appendString:@", "];
                }
            if (c == 'i')
                {
                [params appendFormat:@"%@u64 i%ld", params.length ? @", " : @"", (long)k];
                [annot appendFormat:@"i%ld", (long)k];
                [off appendFormat:@" + i%ld * _stride[%ld]", (long)k, (long)k];
                [soff appendFormat:@" + i%ld * _sstride[%ld]", (long)k, (long)k];
                [src appendFormat:@"i%ld", (long)k];
                continue;
                }
            if (hasLo)
                {
                [params appendFormat:@"%@u64 s%ld", params.length ? @", " : @"", (long)k];
                [off appendFormat:@" + s%ld * _stride[%ld]", (long)k, (long)k];
                if (!tiled)
                    [soff appendFormat:@" + s%ld * _sstride[%ld]", (long)k, (long)k];
                }
            if (hasHi)
                [params appendFormat:@"%@u64 e%ld", params.length ? @", " : @"", (long)k];
            NSString* dots = (c == 'R' || c == 'T') ? @"..." : @"..";
            [annot appendFormat:@"%@%@%@", hasLo ? [NSString stringWithFormat:@"s%ld", (long)k] : @"", dots,
                                hasHi ? [NSString stringWithFormat:@"e%ld", (long)k] : @""];
            NSString* end = hasHi ? [NSString stringWithFormat:@"e%ld%@", (long)k, (c == 'R' || c == 'T') ? @" + 1" : @""]
                                  : [NSString stringWithFormat:@"_shape[%ld]", (long)k];
            NSString* shape = hasLo ? [NSString stringWithFormat:@"%@ - s%ld", end, (long)k] : end;
            if (tiled)
                {
                NSUInteger q = (NSUInteger)(k - (rank - 2));
                if (hasLo)
                    lo[q] = [NSString stringWithFormat:@"s%ld", (long)k];
                hi[q] = end;
                }
            [view appendFormat:@"v._shape[%ld] = %@;\nv._stride[%ld] = _stride[%ld];\nv._sstride[%ld] = _sstride[%ld];\n", (long)j,
                               shape, (long)j, (long)k, (long)j, (long)k];
            [shapes appendFormat:@"%@%@", j ? @", " : @"", shape];
            NSString* jv = j == r - 2 ? @"jr" : j == r - 1 ? @"jc" : [NSString stringWithFormat:@"j%ld", (long)j];
            if (hasLo)
                [src appendFormat:@"s%ld + %@", (long)k, jv];
            else
                [src appendString:jv];
            j++;
            }
        [soff appendFormat:@" + (lo0 / %ld) * _sstride[%ld] + (lo1 / %ld) * _sstride[%ld]", (long)tr, (long)(rank - 2), (long)tc,
                           (long)(rank - 1)];
        NSString* bounds = [NSString stringWithFormat:@"u64 lo0 = %@;\nu64 hi0 = %@;\nu64 lo1 = %@;\nu64 hi1 = %@;\n", lo[0], hi[0], lo[1], hi[1]];
        NSString* whole = [NSString stringWithFormat:@"lo0 %% %ld == 0 && (hi0 %% %ld == 0 || hi0 == _shape[%ld]) && lo1 %% %ld == 0 && "
                                                     @"(hi1 %% %ld == 0 || hi1 == _shape[%ld])",
                                                     (long)tr, (long)tr, (long)(rank - 2), (long)tc, (long)tc, (long)(rank - 1)];
        // The slice as an assignment's target: a view, or the program stops.
        [s appendFormat:@"%@ __wslice_%@(%@)\n{\n%@if (!(%@))\n_xt_mxt_fail_slice();\n%@ v;\nv._storage = _storage;\nv._offset = %@;\n"
                        @"v._soffset = %@;\n%@return v;\n}\n",
                        res, p, params.length ? params : @"void", bounds, whole, res, off, soff, view];
        [s appendFormat:@"%@ __slice_%@(%@) :operator(self[%@])\n{\n%@if (%@)\n{\n%@ v;\nv._storage = _storage;\nv._offset = %@;\n"
                        @"v._soffset = %@;\n%@return v;\n}\n",
                        res, p, params.length ? params : @"void", annot, bounds, whole, res, off, soff, view];
        [s appendFormat:@"%@ c = %@_make(%@);\n", res, res, shapes];
        [s appendString:XTMxTileFill(@"c", r, tr, tc, [NSString stringWithFormat:@"self._get(%@)", src])];
        [s appendString:@"return c;\n}\n"];
        }
    return s;
    }

static NSString* XTTensorMxTileSource(NSString* name, NSString* elem, NSInteger rank, NSArray<NSString*>* patterns)
    {
    NSString* e = nil;
    NSInteger tr = 0, tc = 0, sc = 0;
    XTMxTileParts(elem, &e, &tr, &tc, &sc);
    NSInteger code = XTMxCode(e);
    NSInteger bits = [e isEqualToString:@"f4"] ? 4 : 8;
    NSInteger sbits = sc == 0 ? 8 : sc == 3 ? 32 : 16;
    NSInteger a = rank - 2, b = rank - 1;
    NSString* ia = [NSString stringWithFormat:@"i%ld", (long)a];
    NSString* ib = [NSString stringWithFormat:@"i%ld", (long)b];
    NSString* idx = XTMxList(@"i", rank, -1, nil);
    NSMutableString* idxParams = [NSMutableString string];
    NSMutableString* dims = [NSMutableString string];
    NSMutableString* count = [NSMutableString string];
    NSMutableString* dprod = [NSMutableString string];
    NSMutableString* sprod = [NSMutableString string];
    for (NSInteger k = 0; k < rank; k++)
        {
        NSString* sep = k ? @", " : @"";
        NSString* mul = k ? @" * " : @"";
        [idxParams appendFormat:@"%@u64 i%ld", sep, (long)k];
        [dims appendFormat:@"%@u64 d%ld", sep, (long)k];
        [count appendFormat:@"%@_shape[%ld]", mul, (long)k];
        [dprod appendFormat:@"%@d%ld", mul, (long)k];
        if (k >= a)
            [sprod appendFormat:@"%@((d%ld + %ld) / %ld)", mul, (long)k, (long)((k == a ? tr : tc) - 1), (long)(k == a ? tr : tc)];
        else
            [sprod appendFormat:@"%@d%ld", mul, (long)k];
        }
    NSString* en = [NSString stringWithFormat:@"__tensor_%@_%ld", [e stringByReplacingOccurrencesOfString:@"$" withString:@"_"],
                                              (long)rank];
    NSString* un = XTMxTileScaleClass(sc, rank);
    NSString* load = [NSString stringWithFormat:@"_xt_mx_load(_storage.data, %ld, %@), _xt_mxt_sload(_storage.sdata, %ld, %@), %ld, %ld",
                                                (long)bits, XTMxTileFlat(rank, ia, ib), (long)sc, XTMxTileScaleFlat(rank, tr, tc, ia, ib),
                                                (long)code, (long)sc];
    NSMutableString* s = [NSMutableString string];
    [s appendFormat:@"class %@\n{\nTensorStorage* _storage;\nu64 _offset;\nu64 _shape[%ld];\nu64 _stride[%ld];\nu64 _soffset;\n"
                    @"u64 _sstride[%ld];\n",
                    name, (long)rank, (long)rank, (long)rank];
    [s appendFormat:@"f64 __getF64(%@)\n{\nreturn _xt_mxt_dec64(%@);\n}\n", idxParams, load];
    [s appendFormat:@"f32 _get(%@) :operator(self[%@])\n{\nreturn _xt_mxt_dec(%@);\n}\n", idxParams, idx, load];
    [s appendFormat:@"void _set(%@, f32 v) :operator(self[%@] = v)\n{\nu64 k0 = %@ %% %ld;\nu64 k1 = %@ %% %ld;\nu64 s0 = %@ - k0;\n"
                    @"u64 s1 = %@ - k1;\nu64 n0 = _shape[%ld] - s0;\nif (n0 > %ld)\nn0 = %ld;\nu64 n1 = _shape[%ld] - s1;\nif (n1 > %ld)\n"
                    @"n1 = %ld;\n_xt_mxt_write(_storage.data, %ld, %ld, %ld, %@, _stride[%ld], _stride[%ld], n0, n1, _storage.sdata, %@, k0, "
                    @"k1, v);\n}\n",
                    idxParams, idx, ia, (long)tr, ib, (long)tc, ia, ib, (long)a, (long)tr, (long)tr, (long)b, (long)tc, (long)tc,
                    (long)bits, (long)code, (long)sc, XTMxTileFlat(rank, @"s0", @"s1"), (long)a, (long)b,
                    XTMxTileScaleFlat(rank, tr, tc, @"s0", @"s1")];
    [s appendFormat:@"void __putBlock(f32* buf, u64 n0, u64 n1, %@)\n{\n_xt_mxt_put(_storage.data, %ld, %ld, %ld, %@, _stride[%ld], "
                    @"_stride[%ld], n0, n1, _storage.sdata, %@, buf);\n}\n",
                    idxParams, (long)bits, (long)code, (long)sc, XTMxTileFlat(rank, ia, ib), (long)a, (long)b,
                    XTMxTileScaleFlat(rank, tr, tc, ia, ib)];
    [s appendString:XTTensorMembersSource(rank, count)];
    [s appendFormat:@"%@ elements(void)\n{\n%@ v;\nv._storage = _storage;\nv._offset = _offset;\n", en, en];
    for (NSInteger k = 0; k < rank; k++)
        [s appendFormat:@"v._shape[%ld] = _shape[%ld];\nv._stride[%ld] = _stride[%ld];\n", (long)k, (long)k, (long)k, (long)k];
    [s appendFormat:@"return v;\n}\n%@ scales(void)\n{\n%@ v;\nv._storage = _storage.scales;\nv._offset = _soffset;\n", un, un];
    for (NSInteger k = 0; k < rank; k++)
        {
        if (k >= a)
            [s appendFormat:@"v._shape[%ld] = (_shape[%ld] + %ld) / %ld;\n", (long)k, (long)k, (long)((k == a ? tr : tc) - 1),
                            (long)(k == a ? tr : tc)];
        else
            [s appendFormat:@"v._shape[%ld] = _shape[%ld];\n", (long)k, (long)k];
        [s appendFormat:@"v._stride[%ld] = _sstride[%ld];\n", (long)k, (long)k];
        }
    // copy(): the patterns and the scales as they are (encoding a decoded
    // tile again need not give the same tile).
    [s appendFormat:@"return v;\n}\n%@ copy(void)\n{\n%@ c = %@_make(%@);\n", name, name, name, XTMxShapes(nil, rank)];
    NSMutableString* fs = [NSMutableString stringWithString:@"_offset"];
    NSMutableString* fc = [NSMutableString stringWithString:@"0"];
    NSMutableString* gs = [NSMutableString stringWithString:@"_soffset"];
    NSMutableString* gc = [NSMutableString stringWithString:@"0"];
    for (NSInteger k = 0; k < rank; k++)
        {
        [s appendFormat:@"for (u64 j%ld = 0; j%ld < _shape[%ld]; j%ld++)\n", (long)k, (long)k, (long)k, (long)k];
        [fs appendFormat:@" + j%ld * _stride[%ld]", (long)k, (long)k];
        [fc appendFormat:@" + j%ld * c._stride[%ld]", (long)k, (long)k];
        [gs appendFormat:@" + j%ld * _sstride[%ld]", (long)k, (long)k];
        [gc appendFormat:@" + j%ld * c._sstride[%ld]", (long)k, (long)k];
        }
    [s appendFormat:@"_xt_mx_store(c._storage.data, %ld, %@, _xt_mx_load(_storage.data, %ld, %@));\n", (long)bits, fc, (long)bits, fs];
    for (NSInteger k = 0; k < rank; k++)
        {
        if (k >= a)
            [s appendFormat:@"for (u64 j%ld = 0; j%ld < (_shape[%ld] + %ld) / %ld; j%ld++)\n", (long)k, (long)k, (long)k,
                            (long)((k == a ? tr : tc) - 1), (long)(k == a ? tr : tc), (long)k];
        else
            [s appendFormat:@"for (u64 j%ld = 0; j%ld < _shape[%ld]; j%ld++)\n", (long)k, (long)k, (long)k, (long)k];
        }
    [s appendFormat:@"_xt_mxt_sstore(c._storage.sdata, %ld, %@, _xt_mxt_sload(_storage.sdata, %ld, %@));\nreturn c;\n}\n", (long)sc, gc,
                    (long)sc, gs];
    [s appendString:XTTensorGuardSource(name, rank)];
    [s appendString:XTTensorMxTileSlices(name, rank, tr, tc, patterns)];
    [s appendString:@"}\n"];
    [s appendFormat:@"%@ %@_make(%@)\n{\n%@ t;\n", name, name, dims, name];
    for (NSInteger k = 0; k < rank; k++)
        [s appendFormat:@"t._shape[%ld] = d%ld;\n", (long)k, (long)k];
    [s appendFormat:@"t._stride[%ld] = 1;\n", (long)(rank - 1)];
    for (NSInteger k = rank - 2; k >= 0; k--)
        [s appendFormat:@"t._stride[%ld] = t._stride[%ld] * d%ld;\n", (long)k, (long)(k + 1), (long)(k + 1)];
    [s appendFormat:@"t._offset = 0;\nt._storage = TensorStorage.alloc(%@, %ld);\nt._sstride[%ld] = 1;\n", dprod, (long)bits,
                    (long)(rank - 1)];
    for (NSInteger k = rank - 2; k >= 0; k--)
        {
        if (k + 1 >= a)
            [s appendFormat:@"t._sstride[%ld] = t._sstride[%ld] * ((d%ld + %ld) / %ld);\n", (long)k, (long)(k + 1), (long)(k + 1),
                            (long)((k + 1 == a ? tr : tc) - 1), (long)(k + 1 == a ? tr : tc)];
        else
            [s appendFormat:@"t._sstride[%ld] = t._sstride[%ld] * d%ld;\n", (long)k, (long)(k + 1), (long)(k + 1)];
        }
    [s appendFormat:@"t._soffset = 0;\nt._storage.scales = TensorStorage.alloc(%@, %ld);\nt._storage.sdata = t._storage.scales.data;\n"
                    @"return t;\n}\n",
                    sprod, (long)sbits];
    return s;
    }

static NSString* XTTensorMxSource(NSString* name, NSString* elem, NSInteger rank, NSArray<NSString*>* patterns, NSUInteger views)
    {
    NSString* e = nil;
    NSInteger B = 0, A = 0, R = 0;
    XTMxClass(name, &e, &B, &A, &R);
    NSInteger code = XTMxCode(e);
    NSInteger bits = [e isEqualToString:@"f4"] ? 4 : 8;
    NSString* idx = XTMxList(@"i", rank, -1, nil);
    NSMutableString* idxParams = [NSMutableString string];
    NSMutableString* dims = [NSMutableString string];
    NSMutableString* count = [NSMutableString string];
    NSMutableString* dprod = [NSMutableString string];
    NSMutableString* sprod = [NSMutableString string];
    for (NSInteger k = 0; k < rank; k++)
        {
        NSString* sep = k ? @", " : @"";
        NSString* mul = k ? @" * " : @"";
        [idxParams appendFormat:@"%@u64 i%ld", sep, (long)k];
        [dims appendFormat:@"%@u64 d%ld", sep, (long)k];
        [count appendFormat:@"%@_shape[%ld]", mul, (long)k];
        [dprod appendFormat:@"%@d%ld", mul, (long)k];
        if (k == A)
            [sprod appendFormat:@"%@((d%ld + %ld) / %ld)", mul, (long)k, (long)(B - 1), (long)B];
        else
            [sprod appendFormat:@"%@d%ld", mul, (long)k];
        }
    NSString* ia = [NSString stringWithFormat:@"i%ld", (long)A];
    NSString* en = [NSString stringWithFormat:@"__tensor_%@_%ld", [e stringByReplacingOccurrencesOfString:@"$" withString:@"_"],
                                              (long)rank];
    NSString* un = [NSString stringWithFormat:@"__tensor_u8_%ld", (long)rank];
    NSMutableString* s = [NSMutableString string];
    [s appendFormat:@"class %@\n{\nTensorStorage* _storage;\nu64 _offset;\nu64 _shape[%ld];\nu64 _stride[%ld];\nu64 _soffset;\n"
                    @"u64 _sstride[%ld];\n",
                    name, (long)rank, (long)rank, (long)rank];
    [s appendFormat:@"f64 __getF64(%@)\n{\nreturn _xt_mx_dec(_xt_mx_load(_storage.data, %ld, %@), _storage.sdata[%@], %ld);\n}\n",
                    idxParams, (long)bits, XTMxFlat(rank, -1, nil), XTMxScaleFlat(rank, A, B, ia), (long)code];
    [s appendFormat:@"f32 _get(%@) :operator(self[%@])\n{\nreturn (f32)_xt_mx_dec(_xt_mx_load(_storage.data, %ld, %@), _storage.sdata[%@], %ld);\n}\n",
                    idxParams, idx, (long)bits, XTMxFlat(rank, -1, nil), XTMxScaleFlat(rank, A, B, ia), (long)code];
    [s appendFormat:@"void _set(%@, f32 v) :operator(self[%@] = v)\n{\nf64 buf[%ld];\nu64 k = %@ %% %ld;\nu64 s = %@ - k;\n"
                    @"u64 n = _shape[%ld] - s;\nif (n > %ld)\nn = %ld;\n_xt_mx_write(_storage.data, %ld, %ld, %@, _stride[%ld], n, "
                    @"_storage.sdata + %@, &buf[0], k, (f64)v);\n}\n",
                    idxParams, idx, (long)B, ia, (long)B, ia, (long)A, (long)B, (long)B, (long)bits, (long)code,
                    XTMxFlat(rank, A, @"s"), (long)A, XTMxScaleFlat(rank, A, B, @"s")];
    [s appendFormat:@"void __putBlock(f64* buf, u64 n, %@)\n{\n_xt_mx_put(_storage.data, %ld, %ld, %@, _stride[%ld], n, "
                    @"_storage.sdata + %@, buf);\n}\n",
                    idxParams, (long)bits, (long)code, XTMxFlat(rank, -1, nil), (long)A, XTMxScaleFlat(rank, A, B, ia)];
    [s appendString:XTTensorMembersSource(rank, count)];
    [s appendFormat:@"%@ elements(void)\n{\n%@ v;\nv._storage = _storage;\nv._offset = _offset;\n", en, en];
    for (NSInteger k = 0; k < rank; k++)
        [s appendFormat:@"v._shape[%ld] = _shape[%ld];\nv._stride[%ld] = _stride[%ld];\n", (long)k, (long)k, (long)k, (long)k];
    [s appendFormat:@"return v;\n}\n%@ scales(void)\n{\n%@ v;\nv._storage = _storage.scales;\nv._offset = _soffset;\n", un, un];
    for (NSInteger k = 0; k < rank; k++)
        {
        if (k == A)
            [s appendFormat:@"v._shape[%ld] = (_shape[%ld] + %ld) / %ld;\n", (long)k, (long)k, (long)(B - 1), (long)B];
        else
            [s appendFormat:@"v._shape[%ld] = _shape[%ld];\n", (long)k, (long)k];
        [s appendFormat:@"v._stride[%ld] = _sstride[%ld];\n", (long)k, (long)k];
        }
    [s appendFormat:@"return v;\n}\n%@ copy(void)\n{\n%@ c = %@_make(%@);\n", name, name, name, XTMxShapes(nil, rank)];
    [s appendString:XTMxFill(@"c", rank, A, B, [NSString stringWithFormat:@"self.__getF64(%@)", XTMxList(@"j", rank, A, @"jq")])];
    [s appendString:@"return c;\n}\n"];
    [s appendString:XTTensorGuardSource(name, rank)];
    [s appendString:XTTensorMxViews(name, rank, views)];
    [s appendString:XTTensorMxSlices(name, rank, A, B, patterns)];
    [s appendString:@"}\n"];
    [s appendFormat:@"%@ %@_make(%@)\n{\n%@ t;\n", name, name, dims, name];
    for (NSInteger k = 0; k < rank; k++)
        [s appendFormat:@"t._shape[%ld] = d%ld;\n", (long)k, (long)k];
    [s appendFormat:@"t._stride[%ld] = 1;\n", (long)(rank - 1)];
    for (NSInteger k = rank - 2; k >= 0; k--)
        [s appendFormat:@"t._stride[%ld] = t._stride[%ld] * d%ld;\n", (long)k, (long)(k + 1), (long)(k + 1)];
    [s appendFormat:@"t._offset = 0;\nt._storage = TensorStorage.alloc(%@, %ld);\nt._sstride[%ld] = 1;\n", dprod, (long)bits,
                    (long)(rank - 1)];
    for (NSInteger k = rank - 2; k >= 0; k--)
        {
        if (k + 1 == A)
            [s appendFormat:@"t._sstride[%ld] = t._sstride[%ld] * ((d%ld + %ld) / %ld);\n", (long)k, (long)(k + 1), (long)(k + 1),
                            (long)(B - 1), (long)B];
        else
            [s appendFormat:@"t._sstride[%ld] = t._sstride[%ld] * d%ld;\n", (long)k, (long)(k + 1), (long)(k + 1)];
        }
    [s appendFormat:@"t._soffset = 0;\nt._storage.scales = TensorStorage.alloc(%@, 8);\nt._storage.sdata = t._storage.scales.data;\nreturn t;\n}\n", sprod];
    return s;
    }

/****************************************************************************\
|* The class a tensor type is: the storage, the element offset, the shapes
|* and the strides, the index operator's get and set, and the members; then
|* `<name>_make` (zero-filled, contiguous, row major). nil for a name that is not
|* a tensor class. The port writes the same text.
\****************************************************************************/
+ (nullable NSString*)tensorClassSource:(NSString*)name
    {
    return [self tensorClassSource:name patterns:@[] shapeRanks:[NSIndexSet indexSet] bcastRanks:[NSIndexSet indexSet] matmul:0];
    }

+ (nullable NSString*)tensorClassSource:(NSString*)name
                               patterns:(NSArray<NSString*>*)patterns
                             shapeRanks:(NSIndexSet*)shapeRanks
                             bcastRanks:(NSIndexSet*)bcastRanks
                                 matmul:(NSUInteger)matmul
    {
    if (![name hasPrefix:@"__tensor_"])
        return nil;
    NSString* body = [name substringFromIndex:9];
    NSRange us = [body rangeOfString:@"_" options:NSBackwardsSearch];
    if (us.location == NSNotFound)
        return nil;
    NSString* elem = [[body substringToIndex:us.location] stringByReplacingOccurrencesOfString:@"_" withString:@"$"];
    NSInteger rank = [body substringFromIndex:us.location + 1].integerValue;
    NSUInteger bits = XTTensorElemBits(elem);
    if (bits == 0 || rank < 1 || rank > 8)
        return nil;
    NSInteger tr = 0, tc = 0, tsc = 0;
    if (XTMxTileParts(elem, nil, &tr, &tc, &tsc))
        return XTTensorMxTileSource(name, elem, rank, patterns);
    if ([elem hasPrefix:@"mx$"])
        return XTTensorMxSource(name, elem, rank, patterns, matmul);
    NSString* E = XTTensorElemSource(elem);
    BOOL f4 = [elem isEqualToString:@"f4"];
    NSMutableString* dims = [NSMutableString string];
    NSMutableString* idx = [NSMutableString string];
    NSMutableString* idxParams = [NSMutableString string];
    NSMutableString* flat = [NSMutableString stringWithString:@"_offset"];
    NSMutableString* count = [NSMutableString string];
    for (NSInteger k = 0; k < rank; k++)
        {
        [dims appendFormat:@"%@u64 d%ld", k ? @", " : @"", (long)k];
        [idx appendFormat:@"%@i%ld", k ? @", " : @"", (long)k];
        [idxParams appendFormat:@"%@u64 i%ld", k ? @", " : @"", (long)k];
        [flat appendFormat:@" + i%ld * _stride[%ld]", (long)k, (long)k];
        [count appendFormat:@"%@_shape[%ld]", k ? @" * " : @"", (long)k];
        }
    NSString* data = f4 ? @"f4[] p = (f4[])_storage.data;"
                        : [NSString stringWithFormat:@"%@* p = (%@*)_storage.data;", E, E];
    NSMutableString* s = [NSMutableString string];
    [s appendFormat:@"class %@\n{\nTensorStorage* _storage;\nu64 _offset;\nu64 _shape[%ld];\nu64 _stride[%ld];\n",
                    name, (long)rank, (long)rank];
    // `new tensor<T, R>(…)`: a free function beside the class, as the
    // result of a static method adopted and then returned is released one
    // time too many.
    NSMutableString* mk = [NSMutableString string];
    [mk appendFormat:@"%@ %@_make(%@)\n{\n%@ t;\n", name, name, dims, name];
    for (NSInteger k = 0; k < rank; k++)
        [mk appendFormat:@"t._shape[%ld] = d%ld;\n", (long)k, (long)k];
    [mk appendFormat:@"t._stride[%ld] = 1;\n", (long)(rank - 1)];
    for (NSInteger k = rank - 2; k >= 0; k--)
        [mk appendFormat:@"t._stride[%ld] = t._stride[%ld] * d%ld;\n", (long)k, (long)(k + 1), (long)(k + 1)];
    NSMutableString* dprod = [NSMutableString string];
    for (NSInteger k = 0; k < rank; k++)
        [dprod appendFormat:@"%@d%ld", k ? @" * " : @"", (long)k];
    [mk appendFormat:@"t._storage = TensorStorage.alloc(%@, %lu);\nreturn t;\n}\n", dprod, (unsigned long)bits];
    [s appendFormat:@"%@ _get(%@) :operator(self[%@])\n{\n%@\nreturn p[%@];\n}\n", E, idxParams, idx, data, flat];
    [s appendFormat:@"void _set(%@, %@ v) :operator(self[%@] = v)\n{\n%@\np[%@] = v;\n}\n", idxParams, E, idx, data, flat];
    [s appendString:XTTensorMembersSource(rank, count)];
    if (f4)
        [s appendString:@"u8* bytes(void)\n{\nreturn _storage.data + (_offset >> 1);\n}\n"];
    else
        [s appendFormat:@"%@* data(void)\n{\nreturn (%@*)_storage.data + _offset;\n}\n", E, E];
    [s appendString:XTTensorViewSource(name, rank, bits, f4 ? @"f4[]" : E, count, patterns, shapeRanks, bcastRanks)];
    if (matmul && rank == 2 && ([elem isEqualToString:@"f32"] || [elem isEqualToString:@"f64"]))
        [s appendString:XTTensorMatmulSource(name, elem, matmul == 2)];
    if (matmul && rank == 2)
        [s appendString:XTTensorMatmulPairSource(name, elem)];
    [s appendString:@"}\n"];
    [s appendString:mk];
    return s;
    }

@end

@implementation XTParser (TensorViews)

// An error the tensor checks find as the unit parses: reported once the
// parse is done (tensorReportDeferred), since an error stops the parse. As
// the port.
- (void)tensorDeferError:(NSString*)msg at:(XTSourceLocation*)loc
    {
    NSMutableArray* d = self.blkState[@"tensorErrors"];
    if (!d)
        self.blkState[@"tensorErrors"] = d = [NSMutableArray array];
    [d addObject:@[ msg, loc ]];
    }

- (void)tensorReportDeferred
    {
    for (NSArray* e in self.blkState[@"tensorErrors"] ?: @[])
        [self.diagnostics emitError:e[0] at:e[1]];
    [self.blkState removeObjectForKey:@"tensorErrors"];
    }

// Does a token spell a decimal integer of at most nine digits?
static BOOL XTTensorSmallDecimal(XTToken* t)
    {
    if (t.type != XTTokenIntLiteral || t.value.length == 0 || t.value.length > 9)
        return NO;
    for (NSUInteger k = 0; k < t.value.length; k++)
        if ([t.value characterAtIndex:k] < '0' || [t.value characterAtIndex:k] > '9')
            return NO;
    return YES;
    }

/****************************************************************************\
|* How the function sets `n`: -1 when anything sets it but its declaration
|* `T n = …` (another assignment, a tuple's target, an increment, its address
|* or `.n`), else how many declarations set it (0 or 1), with the index of
|* the token after the `=` in `at`. As the port's parTensorSets.
\****************************************************************************/
- (NSInteger)parTensorSets:(NSString*)n end:(NSUInteger)end at:(NSUInteger*)at
    {
    NSArray<XTToken*>* tk = self.tokens;
    NSUInteger count = tk.count;
    NSInteger sets = 0;
    *at = NSNotFound;
    for (NSUInteger i = self.fnTok; i < end && i < count; i++)
        {
        XTToken* t = tk[i];
        if (t.type != XTTokenIdentifier || ![t.value isEqualToString:n])
            continue;
        XTTokenType before = i > 0 ? tk[i - 1].type : (XTTokenType)0;
        XTTokenType after = i + 1 < count ? tk[i + 1].type : (XTTokenType)0;
        if (before == XTTokenAmpersand || before == XTTokenPlusPlus || before == XTTokenMinusMinus || before == XTTokenDot ||
            before == XTTokenArrow)
            return -1;
        if (after == XTTokenPlusPlus || after == XTTokenMinusMinus)
            return -1;
        if (after >= XTTokenAssign && after <= XTTokenRorAssign)
            {
            // A declaration names its type first: a class (a tensor's
            // included) or a built-in type.
            BOOL typed = before == XTTokenIdentifier || (i > 0 && tk[i - 1].isTypeKeyword);
            if (after != XTTokenAssign || !typed || sets > 0)
                return -1;
            sets = 1;
            *at = i + 2;
            continue;
            }
        if (after == XTTokenComma || after == XTTokenRParen)
            {
            NSInteger depth = 0;
            for (NSUInteger j = i + 1; j < end && j < count; j++)
                {
                XTTokenType u = tk[j].type;
                if (u == XTTokenSemicolon || u == XTTokenLBrace || u == XTTokenRBrace)
                    break;
                if (u == XTTokenLParen)
                    depth++;
                else if (u == XTTokenRParen)
                    {
                    if (depth == 0)
                        {
                        if (j + 1 < count && tk[j + 1].type == XTTokenAssign)
                            return -1;
                        break;
                        }
                    depth--;
                    }
                }
            }
        }
    return sets;
    }

// `n` is set once, where the function declares it: the index of the token
// after its `=`, or NSNotFound.
- (NSUInteger)parTensorSetOnce:(NSString*)n end:(NSUInteger)end
    {
    NSUInteger at = NSNotFound;
    return [self parTensorSets:n end:end at:&at] == 1 ? at : NSNotFound;
    }

/****************************************************************************\
|* The fresh local a captured tensor's storage is: itself when it is fresh
|* (parTensorFresh), else, for a local set once from a view of another,
|* `n = x[…]`, `x.transpose()`, `x.permute(…)` or `x.view(…)`, x's; nil when
|* there is none (a broadcast, a reshape, a parameter, anything else). As the
|* port's parTensorRoot.
\****************************************************************************/
- (nullable NSString*)parTensorRoot:(NSString*)n end:(NSUInteger)end
    {
    NSArray<XTToken*>* tk = self.tokens;
    for (int depth = 0; depth < 8 && n; depth++)
        {
        if ([self parTensorFresh:n end:end])
            return n;
        NSUInteger at = [self parTensorSetOnce:n end:end];
        if (at == NSNotFound || at + 2 >= tk.count || tk[at].type != XTTokenIdentifier)
            return nil;
        BOOL view = tk[at + 1].type == XTTokenLBracket ||
                    (tk[at + 1].type == XTTokenDot && tk[at + 2].type == XTTokenIdentifier &&
                     ([tk[at + 2].value isEqualToString:@"transpose"] || [tk[at + 2].value isEqualToString:@"permute"] ||
                      [tk[at + 2].value isEqualToString:@"view"]));
        if (!view)
            return nil;
        n = tk[at].value;
        }
    return nil;
    }

// `n` keeps one value through the function: a local set once where it is
// declared, or a parameter of the function never set.
- (BOOL)parTensorUnset:(NSString*)n end:(NSUInteger)end
    {
    NSUInteger at = NSNotFound;
    NSInteger sets = [self parTensorSets:n end:end at:&at];
    if (sets == 1)
        return YES;
    if (sets != 0 || self.fnTok == 0)
        return NO;
    // A parameter: named between the parentheses before the body.
    NSArray<XTToken*>* tk = self.tokens;
    NSUInteger i = self.fnTok;
    while (i > 0 && tk[i - 1].type != XTTokenRParen)
        i--;
    NSInteger depth = 0;
    while (i > 0)
        {
        i--;
        XTTokenType u = tk[i].type;
        if (u == XTTokenRParen)
            depth++;
        else if (u == XTTokenLParen && --depth == 0)
            return NO;
        else if (u == XTTokenIdentifier && depth == 1 && [tk[i].value isEqualToString:n])
            return YES;
        else if (u == XTTokenSemicolon || u == XTTokenLBrace || u == XTTokenRBrace)
            return NO;
        }
    return NO;
    }

// The dimensions a fresh local was made with, `T n = new tensor<…>(4, 6)`,
// when each is a decimal literal; nil otherwise.
- (nullable NSArray<NSNumber*>*)tensorLiteralDims:(NSString*)n
    {
    NSUInteger end = [self parFuseFnEnd];
    NSUInteger at = [self parTensorSetOnce:n end:end];
    NSArray<XTToken*>* tk = self.tokens;
    if (at == NSNotFound || at + 1 >= tk.count || tk[at].type != XTTokenIdentifier || ![tk[at].value hasPrefix:@"__tensor_"] ||
        ![tk[at].value hasSuffix:@"_make"] || tk[at + 1].type != XTTokenLParen)
        return nil;
    NSMutableArray<NSNumber*>* dims = [NSMutableArray array];
    for (NSUInteger j = at + 2; j + 1 < tk.count; j += 2)
        {
        if (!XTTensorSmallDecimal(tk[j]))
            return nil;
        [dims addObject:@(tk[j].value.longLongValue)];
        if (tk[j + 1].type == XTTokenRParen)
            return dims;
        if (tk[j + 1].type != XTTokenComma)
            return nil;
        }
    return nil;
    }

// Do strides exist that give the shapes `ns` over a view with shapes `os`
// and strides `ot` (the element counts equal)? The test view() makes as it
// runs (_xt_tensor_strides in TensorStorage.xc). As the port.
static BOOL XTTensorStridesFit(NSArray<NSNumber*>* os, NSArray<NSNumber*>* ot, NSArray<NSNumber*>* ns)
    {
    long long n = 1;
    for (NSNumber* d in os)
        n *= d.longLongValue;
    if (n == 0)
        return YES;
    NSInteger vd = (NSInteger)ns.count - 1;
    long long base = ot.lastObject.longLongValue, tn = 1, vn = 1;
    NSInteger td = (NSInteger)os.count;
    while (td > 0)
        {
        td--;
        tn *= os[td].longLongValue;
        if (td == 0 || (os[td - 1].longLongValue != 1 && ot[td - 1].longLongValue != tn * base))
            {
            while (vd >= 0 && (vn < tn || ns[vd].longLongValue == 1))
                {
                vn *= ns[vd].longLongValue;
                vd--;
                }
            if (vn != tn)
                return NO;
            if (td > 0)
                {
                base = ot[td - 1].longLongValue;
                tn = 1;
                vn = 1;
                }
            }
        }
    return vd == -1;
    }

// A shape as a message writes it: `3 x 4`.
static NSString* XTTensorShapeText(NSArray<NSNumber*>* s)
    {
    NSMutableString* t = [NSMutableString string];
    for (NSNumber* d in s)
        [t appendFormat:@"%@%lld", t.length ? @" x " : @"", d.longLongValue];
    return t;
    }

// The dimension where two shapes do not broadcast (counted in the larger
// rank), or -1 when they do, with the shape they broadcast to in `out`.
static NSInteger XTTensorBroadcastFault(NSArray<NSNumber*>* a, NSArray<NSNumber*>* b, NSMutableArray<NSNumber*>* out)
    {
    NSUInteger r = MAX(a.count, b.count);
    for (NSUInteger k = 0; k < r; k++)
        {
        long long x = k + a.count >= r ? a[k + a.count - r].longLongValue : 1;
        long long y = k + b.count >= r ? b[k + b.count - r].longLongValue : 1;
        if (x != y && y != 1 && x != 1)
            return (NSInteger)k;
        [out addObject:@(x == 1 ? y : x)];
        }
    return -1;
    }

// The shape of an expression known as it parses: a local made once with
// literal dimensions, a literal (no dimensions), and the element-wise
// expressions over them. nil when it is not known (or does not broadcast,
// which is reported where it happens).
- (nullable NSArray<NSNumber*>*)tensorConstantShape:(XTASTNode*)n
    {
    if ([n isKindOfClass:[XTIdentifierNode class]])
        return [self tensorLiteralDims:((XTIdentifierNode*)n).identName];
    if ([n isKindOfClass:[XTLiteralIntNode class]])
        return ((XTLiteralIntNode*)n).isNil ? nil : @[];
    if ([n isKindOfClass:[XTLiteralFloatNode class]])
        return @[];
    if ([n isKindOfClass:[XTUnaryExprNode class]] && ((XTUnaryExprNode*)n).op == XTUnaryOpNeg)
        return [self tensorConstantShape:((XTUnaryExprNode*)n).operand];
    if ([n isKindOfClass:[XTCastExprNode class]] && [((XTCastExprNode*)n).castType.displayName hasPrefix:@"__tensor_"])
        return [self tensorConstantShape:((XTCastExprNode*)n).operand];
    if ([n isKindOfClass:[XTMethodCallExprNode class]])
        {
        XTMethodCallExprNode* m = (XTMethodCallExprNode*)n;
        // x.transpose() and a.matmul(b) of known rank-2 shapes.
        if ([m.methodName isEqualToString:@"transpose"] && m.arguments.count == 0)
            {
            NSArray<NSNumber*>* a = [self tensorConstantShape:m.receiver];
            return a.count == 2 ? @[ a[1], a[0] ] : nil;
            }
        if ([m.methodName isEqualToString:@"matmul"] && m.arguments.count == 1)
            {
            NSArray<NSNumber*>* a = [self tensorConstantShape:m.receiver];
            NSArray<NSNumber*>* b = a.count == 2 ? [self tensorConstantShape:m.arguments[0]] : nil;
            return b.count == 2 && [a[1] isEqualToNumber:b[0]] ? @[ a[0], b[1] ] : nil;
            }
        if (![m.receiver isKindOfClass:[XTIdentifierNode class]] ||
            ![((XTIdentifierNode*)m.receiver).identName isEqualToString:@"Math"] || m.arguments.count == 0 || m.arguments.count > 2)
            return nil;
        NSArray<NSNumber*>* a = [self tensorConstantShape:m.arguments[0]];
        if (m.arguments.count == 1 || !a)
            return a;
        NSArray<NSNumber*>* b = [self tensorConstantShape:m.arguments[1]];
        NSMutableArray<NSNumber*>* out = [NSMutableArray array];
        return b && XTTensorBroadcastFault(a, b, out) < 0 ? out : nil;
        }
    if ([n isKindOfClass:[XTBinaryExprNode class]])
        {
        XTBinaryExprNode* b = (XTBinaryExprNode*)n;
        XTBinaryOp op = b.op;
        if (!(op == XTBinaryOpAdd || op == XTBinaryOpSub || op == XTBinaryOpMul || op == XTBinaryOpDiv || op == XTBinaryOpMod ||
              op == XTBinaryOpEq || op == XTBinaryOpNeq || op == XTBinaryOpLt || op == XTBinaryOpGt || op == XTBinaryOpLe ||
              op == XTBinaryOpGe))
            return nil;
        NSArray<NSNumber*>* x = [self tensorConstantShape:b.left];
        NSArray<NSNumber*>* y = x ? [self tensorConstantShape:b.right] : nil;
        NSMutableArray<NSNumber*>* out = [NSMutableArray array];
        return y && XTTensorBroadcastFault(x, y, out) < 0 ? out : nil;
        }
    return nil;
    }

- (void)tensorCheckConstantShapes:(XTASTNode*)node at:(XTSourceLocation*)loc
    {
    if (self.tensorNames.count == 0 || ![node isKindOfClass:[XTBinaryExprNode class]])
        return;
    XTBinaryExprNode* bin = (XTBinaryExprNode*)node;
    XTBinaryOp op = bin.op;
    if (!(op == XTBinaryOpAdd || op == XTBinaryOpSub || op == XTBinaryOpMul || op == XTBinaryOpDiv || op == XTBinaryOpMod ||
          op == XTBinaryOpEq || op == XTBinaryOpNeq || op == XTBinaryOpLt || op == XTBinaryOpGt || op == XTBinaryOpLe ||
          op == XTBinaryOpGe))
        return;
    NSArray<NSNumber*>* a = [self tensorConstantShape:bin.left];
    NSArray<NSNumber*>* b = a ? [self tensorConstantShape:bin.right] : nil;
    if (!b || (a.count == 0 && b.count == 0))
        return;
    NSMutableArray<NSNumber*>* out = [NSMutableArray array];
    NSInteger k = XTTensorBroadcastFault(a, b, out);
    if (k < 0)
        return;
    NSUInteger rk = MAX(a.count, b.count);
    long long x = (NSUInteger)k + a.count >= rk ? a[k + a.count - rk].longLongValue : 1;
    long long y = (NSUInteger)k + b.count >= rk ? b[k + b.count - rk].longLongValue : 1;
    [self tensorDeferError:[NSString stringWithFormat:@"tensor shapes %@ and %@ do not broadcast: dimension %ld has sizes %lld and "
                                                      @"%lld; each must be the same, or 1",
                                                      XTTensorShapeText(a), XTTensorShapeText(b), (long)k, x, y]
                        at:loc];
    }

/****************************************************************************\
|* A view or reshape whose shapes are known as it parses: `n.view(…)` with
|* literal shapes, n a local made once with literal dimensions and never set
|* again, perhaps through transpose() and permute(…) with literals first.
|* The element counts must be equal, and view() needs strides that keep the
|* elements in place; the same tests stop the program at run time. As the
|* port's tensorCheckConstantView.
\****************************************************************************/
- (void)tensorCheckConstantView:(XTMethodCallExprNode*)call
    {
    if ([call.methodName isEqualToString:@"matmul"])
        {
        [self tensorCheckConstantMatmul:call];
        return;
        }
    BOOL view = [call.methodName isEqualToString:@"view"];
    if ((!view && ![call.methodName isEqualToString:@"reshape"]) || self.tensorNames.count == 0)
        return;
    NSMutableArray<NSNumber*>* want = [NSMutableArray array];
    for (XTASTNode* a in call.arguments)
        {
        if (![a isKindOfClass:[XTLiteralIntNode class]] || ((XTLiteralIntNode*)a).isNil)
            return;
        [want addObject:@(((XTLiteralIntNode*)a).intValue)];
        }
    NSMutableArray<XTMethodCallExprNode*>* chain = [NSMutableArray array];
    XTASTNode* r = call.receiver;
    while ([r isKindOfClass:[XTMethodCallExprNode class]])
        {
        XTMethodCallExprNode* m = (XTMethodCallExprNode*)r;
        BOOL ok = [m.methodName isEqualToString:@"transpose"] && m.arguments.count == 0;
        if ([m.methodName isEqualToString:@"permute"])
            {
            ok = YES;
            for (XTASTNode* a in m.arguments)
                if (![a isKindOfClass:[XTLiteralIntNode class]] || ((XTLiteralIntNode*)a).isNil)
                    ok = NO;
            }
        if (!ok)
            return;
        [chain insertObject:m atIndex:0];
        r = m.receiver;
        }
    if (![r isKindOfClass:[XTIdentifierNode class]] || want.count == 0)
        return;
    NSString* n = ((XTIdentifierNode*)r).identName;
    NSArray<NSNumber*>* dims = [self tensorLiteralDims:n];
    if (!dims)
        return;
    NSUInteger rank = dims.count;
    NSMutableArray<NSNumber*>* shape = [dims mutableCopy];
    NSMutableArray<NSNumber*>* stride = [NSMutableArray arrayWithCapacity:rank];
    long long st = 1;
    for (NSUInteger k = 0; k < rank; k++)
        [stride addObject:@0];
    for (NSInteger k = (NSInteger)rank - 1; k >= 0; k--)
        {
        stride[(NSUInteger)k] = @(st);
        st *= dims[(NSUInteger)k].longLongValue;
        }
    for (XTMethodCallExprNode* m in chain)
        {
        NSMutableArray<NSNumber*>* ps = [NSMutableArray array];
        if ([m.methodName isEqualToString:@"transpose"])
            {
            if (rank != 2)
                return;
            [ps addObjectsFromArray:@[ @1, @0 ]];
            }
        else
            {
            if (m.arguments.count != rank)
                return;
            NSMutableIndexSet* seen = [NSMutableIndexSet indexSet];
            for (XTASTNode* a in m.arguments)
                {
                int64_t v = ((XTLiteralIntNode*)a).intValue;
                if (v < 0 || v >= (int64_t)rank || [seen containsIndex:(NSUInteger)v])
                    return;
                [seen addIndex:(NSUInteger)v];
                [ps addObject:@(v)];
                }
            }
        NSArray<NSNumber*>* s0 = [shape copy];
        NSArray<NSNumber*>* t0 = [stride copy];
        for (NSUInteger k = 0; k < rank; k++)
            {
            shape[k] = s0[ps[k].unsignedIntegerValue];
            stride[k] = t0[ps[k].unsignedIntegerValue];
            }
        }
    long long have = 1, asked = 1;
    for (NSNumber* d in shape)
        have *= d.longLongValue;
    for (NSNumber* d in want)
        asked *= d.longLongValue;
    if (have != asked)
        [self tensorDeferError:[NSString stringWithFormat:@"%@() of '%@', which holds %lld element%@, as %lld: the counts must be "
                                                          @"equal",
                                                          call.methodName, n, have, have == 1 ? @"" : @"s", asked]
                            at:call.location];
    else if (view && !XTTensorStridesFit(shape, stride, want))
        [self tensorDeferError:[NSString stringWithFormat:@"view() cannot reshape this view of '%@' in place: its elements are "
                                                          @"not contiguous where the new shape merges dimensions; reshape() "
                                                          @"copies them, or copy() it first",
                                                          n]
                            at:call.location];
    }

/****************************************************************************\
|* `a.matmul(b)` and `c.matmul(a, b)` whose shapes are known as it parses
|* (tensorConstantShape): a's columns must equal b's rows, and c must have
|* the product's shape; the same tests stop the program at run time. As the
|* port's tensorCheckConstantMatmul.
\****************************************************************************/
- (void)tensorCheckConstantMatmul:(XTMethodCallExprNode*)call
    {
    if (self.tensorNames.count == 0 || call.arguments.count == 0 || call.arguments.count > 2)
        return;
    BOOL into = call.arguments.count == 2;
    NSArray<NSNumber*>* a = [self tensorConstantShape:into ? call.arguments[0] : call.receiver];
    NSArray<NSNumber*>* b = a.count == 2 ? [self tensorConstantShape:into ? call.arguments[1] : call.arguments[0]] : nil;
    if (b.count != 2)
        return;
    if (![a[1] isEqualToNumber:b[0]])
        {
        [self tensorDeferError:[NSString stringWithFormat:@"matmul of a %@ tensor by a %@ one: the first's columns must equal the "
                                                          @"second's rows",
                                                          XTTensorShapeText(a), XTTensorShapeText(b)]
                            at:call.location];
        return;
        }
    NSArray<NSNumber*>* c = into ? [self tensorConstantShape:call.receiver] : nil;
    if (c.count == 2 && (![c[0] isEqualToNumber:a[0]] || ![c[1] isEqualToNumber:b[1]]))
        [self tensorDeferError:[NSString stringWithFormat:@"c.matmul(a, b) of a %@ product into a %@ tensor: the destination must "
                                                          @"have the product's shape",
                                                          XTTensorShapeText(@[ a[0], b[1] ]), XTTensorShapeText(c)]
                            at:call.location];
    }

/****************************************************************************\
|* A write through a broadcast view, where it shows as it parses: `x.broad
|* cast(…)[i, j] = v`, or through a local set once from `x.broadcast(…)` and
|* never again. A broadcast repeats elements (stride 0), so one write would
|* change every element it repeats. As the port's tensorCheckBroadcastWrite.
\****************************************************************************/
- (void)tensorCheckBroadcastWrite:(XTASTNode*)lhs at:(XTSourceLocation*)loc
    {
    if (![lhs isKindOfClass:[XTSubscriptExprNode class]] || self.tensorNames.count == 0)
        return;
    XTASTNode* b = ((XTSubscriptExprNode*)lhs).base;
    BOOL bc = [b isKindOfClass:[XTMethodCallExprNode class]] &&
              [((XTMethodCallExprNode*)b).methodName isEqualToString:@"broadcast"];
    if (!bc && [b isKindOfClass:[XTIdentifierNode class]])
        {
        NSUInteger at = [self parTensorSetOnce:((XTIdentifierNode*)b).identName end:[self parFuseFnEnd]];
        NSArray<XTToken*>* tk = self.tokens;
        bc = at != NSNotFound && at >= 2 && at + 3 < tk.count && [tk[at - 3].value hasPrefix:@"__tensor_"] &&
             tk[at].type == XTTokenIdentifier && tk[at + 1].type == XTTokenDot &&
             [tk[at + 2].value isEqualToString:@"broadcast"] && tk[at + 3].type == XTTokenLParen;
        }
    if (bc)
        [self tensorDeferError:@"a write through a broadcast view would change every element it repeats; write to the tensor "
                               @"it was taken from, or copy() it first"
                            at:loc];
    }

/****************************************************************************\
|* Two captured tensors a block may write both: slices of one tensor that
|* split its first dimension at the same place, `a = t[lo..h, …]` (or `..h`)
|* and `b = t[h.., …]` (or `h..hi`). Each of a, b and t is set once where it
|* is declared (or is a parameter never set), and h is the same tokens in
|* both, each a decimal literal, an operator or a name likewise set once (or
|* never). As the port's parTensorDisjoint.
\****************************************************************************/
- (BOOL)parTensorDisjoint:(NSString*)a with:(NSString*)b end:(NSUInteger)end
    {
    NSArray<XTToken*>* tk = self.tokens;
    NSUInteger at[2] = {[self parTensorSetOnce:a end:end], [self parTensorSetOnce:b end:end]};
    NSArray<XTToken*>* split[2] = {nil, nil};
    NSString* root = nil;
    for (int w = 0; w < 2; w++)
        {
        NSUInteger i = at[w];
        if (i == NSNotFound || i + 2 >= end || tk[i].type != XTTokenIdentifier || tk[i + 1].type != XTTokenLBracket)
            return NO;
        if (root && ![root isEqualToString:tk[i].value])
            return NO;
        root = tk[i].value;
        // The first position, up to its comma or the bracket, at depth 0.
        NSUInteger j = i + 2, dots = NSNotFound;
        NSInteger depth = 0;
        for (; j < end; j++)
            {
            XTTokenType u = tk[j].type;
            if (depth == 0 && (u == XTTokenComma || u == XTTokenRBracket))
                break;
            if (u == XTTokenLParen || u == XTTokenLBracket)
                depth++;
            else if (u == XTTokenRParen || u == XTTokenRBracket)
                depth--;
            else if (depth == 0 && u == XTTokenEllipsis)
                return NO;
            else if (depth == 0 && u == XTTokenDotDot && dots == NSNotFound)
                dots = j;
            }
        if (dots == NSNotFound || j >= end)
            return NO;
        // a ends at h, b starts at h.
        NSRange h = w == 0 ? NSMakeRange(dots + 1, j - dots - 1) : NSMakeRange(i + 2, dots - i - 2);
        if (h.length == 0)
            return NO;
        split[w] = [tk subarrayWithRange:h];
        }
    if (split[0].count != split[1].count)
        return NO;
    if (![self parTensorUnset:root end:end])
        return NO;
    for (NSUInteger k = 0; k < split[0].count; k++)
        {
        XTToken* x = split[0][k];
        XTToken* y = split[1][k];
        if (x.type != y.type || ![x.value isEqualToString:y.value])
            return NO;
        if (x.type == XTTokenIdentifier)
            {
            if (k + 1 < split[0].count && (split[0][k + 1].type == XTTokenLParen || split[0][k + 1].type == XTTokenDot ||
                                           split[0][k + 1].type == XTTokenArrow || split[0][k + 1].type == XTTokenLBracket))
                return NO;
            if (![self parTensorUnset:x.value end:end])
                return NO;
            }
        else if (!(x.type == XTTokenIntLiteral || x.type == XTTokenPlus || x.type == XTTokenMinus || x.type == XTTokenStar ||
                   x.type == XTTokenSlash || x.type == XTTokenLParen || x.type == XTTokenRParen))
            return NO;
        }
    return YES;
    }

@end
