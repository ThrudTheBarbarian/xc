#import "XTDiagnosticEngine.h"

/****************************************************************************\
|* Return the kebab-case name for a warning category (e.g. "escape").
|* @param cat  The warning category enum value.
|* @return  The category name string, or empty string for XTWarnNone.
\****************************************************************************/
NSString* XTWarningCategoryName(XTWarningCategory cat)
    {
    switch (cat)
        {
    case XTWarnNone:
        return @"";
    case XTWarnEscape:
        return @"escape";
    case XTWarnClassInit:
        return @"class-init";
    case XTWarnUnknownAnnotation:
        return @"unknown-annotation";
    case XTWarnUnknownPragma:
        return @"unknown-pragma";
    case XTWarnPrintfFormat:
        return @"printf-format";
    case XTWarnUnownedBound:
        return @"unowned-bound";
    case XTWarnCloakedTransitive:
        return @"cloaked-transitive";
    case XTWarnUnreachableCatch:
        return @"unreachable-catch";
    case XTWarnComment:
        return @"comment";
    // These three were in the enum and in AllNames but never here, so
    // XTWarningCategoryName() returned "" for them — the same three-place
    // drift the note in AllNames describes, caught from the other side.
    case XTWarnPackedAlign:
        return @"packed-align";
    case XTWarnRangeInitCount:
        return @"range-init-count";
    case XTWarnCovariantReturn:
        return @"covariant-return";
    case XTWarnUnguardedAction:
        return @"unguarded-action";
    case XTWarnToolchainFallback:
        return @"toolchain-fallback";
    case XTWarnReturnType:
        return @"return-type";
    case XTWarnParScatter:
        return @"par-scatter";
    case XTWarnParAuto:
        return @"par-auto";
    case XTWarnParGpu:
        return @"par-gpu";
    case XTWarnRetainCycle:
        return @"retain-cycle";
    case XTWarnValueCopy:
        return @"value-copy";
    case XTWarnCtDivision:
        return @"ct-division";
    case XTWarnAsmClobbers:
        return @"asm-clobbers";
    case XTWarnParFields:
        return @"par-fields";
    case XTWarnSecretCopy:
        return @"secret-copy";
    case XTWarnSecretTiming:
        return @"secret-timing";
    case XTWarnGetterInTarget:
        return @"getter-in-target";
        }
    return @"";
    }

/****************************************************************************\
|* Look up a warning category by its kebab-case name.
|* @param name  The category name (e.g. "escape").
|* @return  The matching enum value, or XTWarnNone if unrecognised.
\****************************************************************************/
XTWarningCategory XTWarningCategoryFromName(NSString* name)
    {
    if ([name isEqualToString:@"escape"])
        return XTWarnEscape;
    if ([name isEqualToString:@"class-init"])
        return XTWarnClassInit;
    if ([name isEqualToString:@"unknown-annotation"])
        return XTWarnUnknownAnnotation;
    if ([name isEqualToString:@"unknown-pragma"])
        return XTWarnUnknownPragma;
    if ([name isEqualToString:@"printf-format"])
        return XTWarnPrintfFormat;
    if ([name isEqualToString:@"unowned-bound"])
        return XTWarnUnownedBound;
    if ([name isEqualToString:@"cloaked-transitive"])
        return XTWarnCloakedTransitive;
    if ([name isEqualToString:@"unreachable-catch"])
        return XTWarnUnreachableCatch;
    if ([name isEqualToString:@"comment"])
        return XTWarnComment;
    if ([name isEqualToString:@"packed-align"])
        return XTWarnPackedAlign;
    if ([name isEqualToString:@"range-init-count"])
        return XTWarnRangeInitCount;
    if ([name isEqualToString:@"covariant-return"])
        return XTWarnCovariantReturn;
    if ([name isEqualToString:@"unguarded-action"])
        return XTWarnUnguardedAction;
    if ([name isEqualToString:@"toolchain-fallback"])
        return XTWarnToolchainFallback;
    if ([name isEqualToString:@"return-type"])
        return XTWarnReturnType;
    if ([name isEqualToString:@"par-scatter"])
        return XTWarnParScatter;
    if ([name isEqualToString:@"par-auto"])
        return XTWarnParAuto;
    if ([name isEqualToString:@"par-gpu"])
        return XTWarnParGpu;
    if ([name isEqualToString:@"retain-cycle"])
        return XTWarnRetainCycle;
    if ([name isEqualToString:@"value-copy"])
        return XTWarnValueCopy;
    if ([name isEqualToString:@"ct-division"])
        return XTWarnCtDivision;
    if ([name isEqualToString:@"asm-clobbers"])
        return XTWarnAsmClobbers;
    if ([name isEqualToString:@"secret-copy"])
        return XTWarnSecretCopy;
    if ([name isEqualToString:@"secret-timing"])
        return XTWarnSecretTiming;
    if ([name isEqualToString:@"getter-in-target"])
        return XTWarnGetterInTarget;
    return XTWarnNone;
    }

/****************************************************************************\
|* Return the list of all known warning category names.
|* @return  An array of kebab-case name strings.
\****************************************************************************/
NSArray<NSString*>* XTWarningCategoryAllNames(void)
    {
    return @[
        @"escape",
        @"class-init",
        @"unknown-annotation",
        @"unknown-pragma",
        @"printf-format",
        @"packed-align",
        @"unowned-bound",
        @"cloaked-transitive",
        // These two had drifted out of the list: the enum, the name mapper and
        // this array are three places that must agree, and only this one is
        // user-visible (it is what `-Wno-<typo>` prints as "known: ...").
        @"unreachable-catch",
        @"comment",
        @"range-init-count",
        @"covariant-return",
        @"toolchain-fallback",
        @"unguarded-action",
        @"return-type",
        @"par-scatter",
        @"par-auto",
        @"par-gpu",
        @"retain-cycle",
        @"value-copy",
        @"ct-division",
        @"asm-clobbers",
        @"secret-copy",
        @"secret-timing",
        @"getter-in-target"
    ];
    }

@implementation XTDiagnostic

/****************************************************************************\
|* A small float's canonical type name as the source writes it: `f8$e5m2` is
|* `f8:pack(e5m2)`, `f8$e4m3$ieee` is `f8:pack(e4m3, ieee)` (XTType
|* packTypeNamed:). Every diagnostic's text passes through here. Mirrored in
|* the port (Types.packSpelling).
\****************************************************************************/
static BOOL XTPackIdentChar(unichar c)
    {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_';
    }

// A block-scaled element name, `mx$<E>$<B>` or `mx$<E>$<B>$a<n>` (XTParser
// fuseMxTypes), as the source writes it: the OCP name when it is one, else
// `mx<E, B>` or `mx<E, B, axis: n>`. Any other name as it is. Mirrored in the
// port (Types.mxSpelling).
static NSString* XTMxElemSpelling(NSString* elem)
    {
    if (![elem hasPrefix:@"mx$"])
        return elem;
    NSDictionary<NSString*, NSString*>* named = @{
        @"mx$f8$32" : @"mxfp8", @"mx$f8$e5m2$32" : @"mxfp8e5", @"mx$f4$32" : @"mxfp4", @"mx$i8$32" : @"mxint8"
    };
    if (named[elem])
        return named[elem];
    NSMutableArray<NSString*>* parts = [[[elem substringFromIndex:3] componentsSeparatedByString:@"$"] mutableCopy];
    // A tile-scaled name, `mx$<E>$<R>x<C>$s<S>`.
    if ([elem isEqualToString:@"mx$f8$128x128$sbf16"])
        return @"fp8block";
    if ([elem isEqualToString:@"mx$f8$128x128$sf32"])
        return @"fp8block32";
    if (parts.count >= 3 && [parts.lastObject hasPrefix:@"s"] && [parts[parts.count - 2] rangeOfString:@"x"].location != NSNotFound)
        {
        NSString* sc = [parts.lastObject substringFromIndex:1];
        NSString* rc = [parts[parts.count - 2] stringByReplacingOccurrencesOfString:@"x" withString:@" x "];
        [parts removeLastObject];
        [parts removeLastObject];
        return [NSString stringWithFormat:@"mx<%@, %@, scale: %@>", [parts componentsJoinedByString:@"$"], rc, sc];
        }
    NSString* axis = nil;
    if (parts.count >= 3 && [parts.lastObject hasPrefix:@"a"])
        {
        axis = [parts.lastObject substringFromIndex:1];
        [parts removeLastObject];
        }
    if (parts.count < 2)
        return elem;
    NSString* b = parts.lastObject;
    [parts removeLastObject];
    NSString* e = [parts componentsJoinedByString:@"$"];
    if (axis)
        return [NSString stringWithFormat:@"mx<%@, %@, axis: %@>", e, b, axis];
    return [NSString stringWithFormat:@"mx<%@, %@>", e, b];
    }

// A tensor class name, `__tensor_<T>_<R>` (XTParser fuseTensorTypes, a
// pack's `$` written `_`), as the source writes it: `tensor<T, R>`, the
// element's pack then spelled below. Mirrored in the port (Types.tensorSpelling).
static NSString* XTTensorSpelling(NSString* text)
    {
    if ([text rangeOfString:@"__tensor_"].location == NSNotFound)
        return text;
    NSUInteger n = text.length;
    NSMutableString* out = [NSMutableString string];
    NSUInteger i = 0;
    while (i < n)
        {
        if (i + 9 < n && [[text substringWithRange:NSMakeRange(i, 9)] isEqualToString:@"__tensor_"] &&
            (i == 0 || !XTPackIdentChar([text characterAtIndex:i - 1])))
            {
            NSUInteger e = i + 9;
            while (e < n && XTPackIdentChar([text characterAtIndex:e]))
                e++;
            // [elem]_[rank], the rank one digit 1..8.
            if (e - i >= 12 && [text characterAtIndex:e - 2] == '_' && [text characterAtIndex:e - 1] >= '1' &&
                [text characterAtIndex:e - 1] <= '8')
                {
                NSString* elem = [[text substringWithRange:NSMakeRange(i + 9, e - 2 - (i + 9))]
                    stringByReplacingOccurrencesOfString:@"_"
                                              withString:@"$"];
                [out appendFormat:@"tensor<%@, %C>", XTMxElemSpelling(elem), [text characterAtIndex:e - 1]];
                i = e;
                continue;
                }
            }
        [out appendFormat:@"%C", [text characterAtIndex:i]];
        i++;
        }
    return out;
    }

static NSString* XTPackSpelling(NSString* text0)
    {
    NSString* text = XTTensorSpelling(text0);
    if ([text rangeOfString:@"$"].location == NSNotFound && [text rangeOfString:@"f4*"].location == NSNotFound)
        return text;
    NSUInteger n = text.length;
    NSMutableString* out = [NSMutableString string];
    NSUInteger i = 0;
    while (i < n)
        {
        // An f4 array reference, a pointer to f4 inside, is written `f4[]`.
        if (i + 3 <= n && [[text substringWithRange:NSMakeRange(i, 3)] isEqualToString:@"f4*"] &&
            (i == 0 || !XTPackIdentChar([text characterAtIndex:i - 1])))
            {
            [out appendString:@"f4[]"];
            i += 3;
            continue;
            }
        NSUInteger head = 0;
        if (i + 3 <= n && [[text substringWithRange:NSMakeRange(i, 3)] isEqualToString:@"f8$"])
            head = 3;
        else if (i + 4 <= n && [[text substringWithRange:NSMakeRange(i, 4)] isEqualToString:@"f16$"])
            head = 4;
        if (head && (i == 0 || !XTPackIdentChar([text characterAtIndex:i - 1])))
            {
            // [u]e<digits>m<digits>, then $<kind>.
            NSUInteger j = i + head;
            NSUInteger split = j;
            if (j < n && [text characterAtIndex:j] == 'u')
                j++;
            BOOL ok = j < n && [text characterAtIndex:j] == 'e';
            if (ok)
                {
                j++;
                NSUInteger d = j;
                while (j < n && [text characterAtIndex:j] >= '0' && [text characterAtIndex:j] <= '9')
                    j++;
                ok = j > d && j < n && [text characterAtIndex:j] == 'm';
                }
            if (ok)
                {
                j++;
                NSUInteger d = j;
                while (j < n && [text characterAtIndex:j] >= '0' && [text characterAtIndex:j] <= '9')
                    j++;
                ok = j > d;
                }
            if (ok)
                {
                NSString* sp = [text substringWithRange:NSMakeRange(split, j - split)];
                NSString* kind = nil;
                if (j < n && [text characterAtIndex:j] == '$')
                    {
                    NSUInteger k = j + 1;
                    while (k < n && [text characterAtIndex:k] >= 'a' && [text characterAtIndex:k] <= 'z')
                        k++;
                    if (k > j + 1)
                        {
                        kind = [text substringWithRange:NSMakeRange(j + 1, k - j - 1)];
                        j = k;
                        }
                    }
                [out appendString:[text substringWithRange:NSMakeRange(i, head - 1)]];
                [out appendString:@":pack("];
                [out appendString:sp];
                if (kind)
                    [out appendFormat:@", %@", kind];
                [out appendString:@")"];
                i = j;
                continue;
                }
            }
        [out appendFormat:@"%C", [text characterAtIndex:i]];
        i++;
        }
    return out;
    }

/****************************************************************************\
|* Initialise a diagnostic record with level, message, and source location.
|* @param level     The severity (note, warning, or error).
|* @param message   The human-readable diagnostic text.
|* @param location  The source location where the diagnostic occurred.
|* @return  An immutable diagnostic record.
\****************************************************************************/
- (instancetype)initWithLevel:(XTDiagnosticLevel)level
                      message:(NSString*)message
                     location:(XTSourceLocation*)location
    {
    self = [super init];
    if (self)
        {
        _level = level;
        _message = [XTPackSpelling(message) copy];
        _location = location;
        }
    return self;
    }

@end

@interface XTDiagnosticEngine ()
@property(nonatomic) NSMutableArray<XTDiagnostic*>* mutableDiagnostics;
@property(nonatomic) BOOL fatalFlag;
@property(nonatomic) NSMutableDictionary<NSString*, NSArray<NSString*>*>* sourceLines;
@property(nonatomic) NSMutableIndexSet* suppressedWarnings;
@end

@implementation XTDiagnosticEngine

static NSMutableDictionary<NSString*, NSArray<NSString*>*>* gHiddenHints;

+ (void)noteHiddenName:(NSString*)name file:(NSString*)file library:(NSString*)library
    {
    if (!gHiddenHints)
        gHiddenHints = [NSMutableDictionary dictionary];
    if (!gHiddenHints[name])
        gHiddenHints[name] = @[ file, library ];
    }

+ (NSString*)withHiddenHint:(NSString*)message
    {
    if (!gHiddenHints.count || !message)
        return message;
    for (NSString* head in @[ @"Undefined identifier '", @"Unknown type '", @"`new` on unknown type '", @"Unknown parent class '" ])
        {
        NSRange r = [message rangeOfString:head];
        if (r.location == NSNotFound)
            continue;
        NSUInteger b = NSMaxRange(r);
        NSRange q = [message rangeOfString:@"'" options:0 range:NSMakeRange(b, message.length - b)];
        if (q.location == NSNotFound || q.location == b)
            return message;
        NSString* name = [message substringWithRange:NSMakeRange(b, q.location - b)];
        NSArray<NSString*>* v = gHiddenHints[name];
        if (!v)
            return message;
        // A file the library was built with as private (--private): no import
        // reaches it. As the port.
        if ([v[0] isEqualToString:@"<private>"])
            return [NSString stringWithFormat:@"%@: %@ is private to %@", message, name, v[1]];
        return [NSString stringWithFormat:@"%@: %@ is in %@, which %@ uses privately; #import \"%@\" to use it here",
                                          message, name, v[0], v[1], v[0]];
        }
    return message;
    }

/****************************************************************************\
|* Initialise an empty diagnostic engine with no stored diagnostics.
|* @return  A fresh diagnostic engine instance.
\****************************************************************************/
- (instancetype)init
    {
    self = [super init];
    if (self)
        {
        _mutableDiagnostics = [NSMutableArray array];
        _sourceLines = [NSMutableDictionary dictionary];
        _suppressedWarnings = [NSMutableIndexSet indexSet];
        _fatalFlag = NO;
        }
    return self;
    }

/****************************************************************************\
|* Return an immutable snapshot of all stored diagnostics.
|* @return  An array of XTDiagnostic records.
\****************************************************************************/
- (NSArray<XTDiagnostic*>*)diagnostics
    {
    return [_mutableDiagnostics copy];
    }

/****************************************************************************\
|* Whether any error has been emitted since the last clear.
|* @return  YES if at least one error-level diagnostic was recorded.
\****************************************************************************/
- (BOOL)hasFatalError
    {
    return _fatalFlag;
    }

/****************************************************************************\
|* Count of error-level diagnostics stored.
|* @return  The number of errors.
\****************************************************************************/
- (NSUInteger)errorCount
    {
    NSUInteger count = 0;
    for (XTDiagnostic* d in _mutableDiagnostics)
        {
        if (d.level == XTDiagnosticLevelError)
            count++;
        }
    return count;
    }

/****************************************************************************\
|* Count of warning-level diagnostics stored.
|* @return  The number of warnings.
\****************************************************************************/
- (NSUInteger)warningCount
    {
    NSUInteger count = 0;
    for (XTDiagnostic* d in _mutableDiagnostics)
        {
        if (d.level == XTDiagnosticLevelWarning)
            count++;
        }
    return count;
    }

/****************************************************************************\
|* Register source text for a file so diagnostics can show the offending line.
|* @param source    The full source text of the file.
|* @param filename  The file path used to key the source line cache.
\****************************************************************************/
- (void)registerSource:(NSString*)source forFile:(NSString*)filename
    {
    _sourceLines[filename] = [source componentsSeparatedByString:@"\n"];
    }

/****************************************************************************\
|* Emit an informational note diagnostic.
|* @param message   The note text.
|* @param location  The source location to associate with the note.
\****************************************************************************/
- (void)emitNote:(NSString*)message at:(XTSourceLocation*)location
    {
    XTDiagnostic* d = [[XTDiagnostic alloc] initWithLevel:XTDiagnosticLevelNote
                                                  message:message
                                                 location:location];
    [_mutableDiagnostics addObject:d];
    }

/****************************************************************************\
|* Emit a non-categorised warning. Only use this for diagnostics
|* the user cannot suppress (explicit `#warning` directives).
|* @param message   The warning text.
|* @param location  The source location where the warning occurred.
\****************************************************************************/
- (void)emitWarning:(NSString*)message at:(XTSourceLocation*)location
    {
    [self emitWarning:message category:XTWarnNone at:location];
    }

/****************************************************************************\
|* Emit a categorised warning. Dropped silently if the category is
|* in the suppressed set (`-Wno-<name>` on the CLI).
|* @param message   The warning text.
|* @param category  The warning category for suppression filtering.
|* @param location  The source location where the warning occurred.
\****************************************************************************/
- (void)emitWarning:(NSString*)message
           category:(XTWarningCategory)category
                 at:(XTSourceLocation*)location
    {
    if (category != XTWarnNone &&
        [_suppressedWarnings containsIndex:(NSUInteger)category])
        {
        return;
        }
    XTDiagnostic* d = [[XTDiagnostic alloc] initWithLevel:XTDiagnosticLevelWarning
                                                  message:message
                                                 location:location];
    [_mutableDiagnostics addObject:d];
    }

/****************************************************************************\
|* Suppress a warning category. Subsequent categorised warnings in
|* that category are dropped before they're added to the diagnostic list.
|* @param category  The category to suppress (XTWarnNone is ignored).
\****************************************************************************/
- (void)suppressWarningCategory:(XTWarningCategory)category
    {
    if (category != XTWarnNone)
        {
        [_suppressedWarnings addIndex:(NSUInteger)category];
        }
    }

/****************************************************************************\
|* Query whether a warning category has been suppressed by -Wno-<name>.
|* @param category  The category to test (XTWarnNone is never suppressed).
|* @return  YES iff a prior suppressWarningCategory: recorded this one.
\****************************************************************************/
- (BOOL)isWarningCategorySuppressed:(XTWarningCategory)category
    {
    if (category == XTWarnNone)
        return NO;
    return [_suppressedWarnings containsIndex:(NSUInteger)category];
    }

/****************************************************************************\
|* Emit an error diagnostic and set the fatal error flag.
|* @param message   The error text.
|* @param location  The source location where the error occurred.
\****************************************************************************/
- (void)emitError:(NSString*)message at:(XTSourceLocation*)location
    {
    XTDiagnostic* d = [[XTDiagnostic alloc] initWithLevel:XTDiagnosticLevelError
                                                  message:message
                                                 location:location];
    [_mutableDiagnostics addObject:d];
    _fatalFlag = YES;
    }

/****************************************************************************\
|* Emit a fatal error diagnostic. Currently equivalent to emitError:.
|* @param message   The error text.
|* @param location  The source location where the error occurred.
\****************************************************************************/
- (void)emitFatalError:(NSString*)message at:(XTSourceLocation*)location
    {
    [self emitError:message at:location];
    }

- (NSUInteger)mark
    {
    return _mutableDiagnostics.count;
    }

- (NSUInteger)errorCountSince:(NSUInteger)mark
    {
    NSUInteger count = 0;
    for (NSUInteger i = mark; i < _mutableDiagnostics.count; i++)
        if (_mutableDiagnostics[i].level == XTDiagnosticLevelError)
            count++;
    return count;
    }

- (void)rollbackTo:(NSUInteger)mark
    {
    (void)[self takeSince:mark];
    }

- (NSArray<XTDiagnostic*>*)takeSince:(NSUInteger)mark
    {
    if (mark >= _mutableDiagnostics.count)
        return @[];
    NSRange r = NSMakeRange(mark, _mutableDiagnostics.count - mark);
    NSArray<XTDiagnostic*>* taken = [_mutableDiagnostics subarrayWithRange:r];
    [_mutableDiagnostics removeObjectsInRange:r];
    _fatalFlag = NO;
    for (XTDiagnostic* d in _mutableDiagnostics)
        if (d.level == XTDiagnosticLevelError)
            _fatalFlag = YES;
    return taken;
    }

- (void)restore:(NSArray<XTDiagnostic*>*)taken
    {
    for (XTDiagnostic* d in taken)
        {
        [_mutableDiagnostics addObject:d];
        if (d.level == XTDiagnosticLevelError)
            _fatalFlag = YES;
        }
    }

/****************************************************************************\
|* Print all diagnostics to stderr in clang style:
|*   filename:line:col: error: message
|*     source line
|*     ~~~^~~~
\****************************************************************************/
- (void)printAll
    {
    for (XTDiagnostic* d in _mutableDiagnostics)
        {
        NSString* levelStr;
        switch (d.level)
            {
        case XTDiagnosticLevelNote:
            levelStr = @"note";
            break;
        case XTDiagnosticLevelWarning:
            levelStr = @"warning";
            break;
        case XTDiagnosticLevelError:
            levelStr = @"error";
            break;
            }

        // ANSI colours: bold white for location, red for error, magenta for warning, cyan for note
        const char* bold = "\033[1m";
        const char* red = "\033[1;31m";
        const char* mag = "\033[1;35m";
        const char* cyan = "\033[1;36m";
        const char* green = "\033[1;32m";
        const char* reset = "\033[0m";
        (void)cyan;
        (void)green;

        const char* levelColor;
        switch (d.level)
            {
        case XTDiagnosticLevelError:
            levelColor = red;
            break;
        case XTDiagnosticLevelWarning:
            levelColor = mag;
            break;
        case XTDiagnosticLevelNote:
            levelColor = cyan;
            break;
            }

        // Line 1: filename:line:col: level: message
        // `ABANDON|` marks a lowering that gave up on a function. The corpus
        // harness reads it from the diagnostic to tally the remaining gaps;
        // the user is told what was not supported, not the marker (bug 556).
        NSString* shown = [d.message hasPrefix:@"ABANDON|"] ? [d.message substringFromIndex:8] : d.message;
        // A name a library keeps to itself: say which file to import (#1674).
        shown = [XTDiagnosticEngine withHiddenHint:shown];
        fprintf(stderr, "%s%s:%s %s%s:%s %s\n",
                bold, d.location.description.UTF8String, reset,
                levelColor, levelStr.UTF8String, reset,
                shown.UTF8String);

        // Line 2: the source line (if available)
        NSArray<NSString*>* lines = _sourceLines[d.location.filename];
        if (lines && d.location.line > 0 && d.location.line <= lines.count)
            {
            NSString* srcLine = lines[d.location.line - 1];
            // Replace tabs with spaces for consistent column alignment
            NSString* displayLine = [srcLine stringByReplacingOccurrencesOfString:@"\t" withString:@"    "];
            fprintf(stderr, " %s\n", displayLine.UTF8String);

            // Line 3: caret indicator
            // Build a string of spaces/tildes up to the column, then a caret
            NSUInteger col = d.location.column;
            if (col > 0)
                col--; // 1-based → 0-based

            // Adjust column for tab expansion
            NSUInteger adjustedCol = 0;
            for (NSUInteger i = 0; i < col && i < srcLine.length; i++)
                {
                if ([srcLine characterAtIndex:i] == '\t')
                    {
                    adjustedCol += 4;
                    }
                else
                    {
                    adjustedCol++;
                    }
                }

            NSMutableString* caret = [NSMutableString stringWithString:@" "];
            for (NSUInteger i = 0; i < adjustedCol; i++)
                {
                [caret appendString:@" "];
                }
            fprintf(stderr, "%s%s^%s\n", green, caret.UTF8String, reset);
            }
        }
    }

/****************************************************************************\
|* Clear all stored diagnostics (used between pipeline stages in tests).
\****************************************************************************/
- (void)clear
    {
    [_mutableDiagnostics removeAllObjects];
    _fatalFlag = NO;
    }

- (void)truncateToCount:(NSUInteger)count
    {
    if (count < _mutableDiagnostics.count)
        [_mutableDiagnostics removeObjectsInRange:NSMakeRange(count, _mutableDiagnostics.count - count)];
    _fatalFlag = NO;
    }

- (void)truncateToCount:(NSUInteger)count fatal:(BOOL)fatal
    {
    [self truncateToCount:count];
    _fatalFlag = fatal;
    }

// The warnings from `mark` on, in their order, ahead of the errors and
// notes, in theirs: a phase's warnings print before the errors that stop it,
// as the port prints them.
- (void)warningsFirstFrom:(NSUInteger)mark
    {
    if (mark >= _mutableDiagnostics.count)
        return;
    NSRange tail = NSMakeRange(mark, _mutableDiagnostics.count - mark);
    NSArray<XTDiagnostic*>* part = [_mutableDiagnostics subarrayWithRange:tail];
    NSMutableArray<XTDiagnostic*>* warn = [NSMutableArray array];
    NSMutableArray<XTDiagnostic*>* rest = [NSMutableArray array];
    for (XTDiagnostic* d in part)
        [(d.level == XTDiagnosticLevelWarning ? warn : rest) addObject:d];
    [warn addObjectsFromArray:rest];
    [_mutableDiagnostics replaceObjectsInRange:tail withObjectsFromArray:warn];
    }

- (void)moveDiagnosticsFrom:(NSUInteger)from to:(NSUInteger)to
    {
    if (from >= _mutableDiagnostics.count || to >= from)
        return;
    NSRange tail = NSMakeRange(from, _mutableDiagnostics.count - from);
    NSArray<XTDiagnostic*>* moved = [_mutableDiagnostics subarrayWithRange:tail];
    [_mutableDiagnostics removeObjectsInRange:tail];
    [_mutableDiagnostics insertObjects:moved atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(to, moved.count)]];
    }

@end
