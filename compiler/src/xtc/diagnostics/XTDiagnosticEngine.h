#import <Foundation/Foundation.h>
#import "XTSourceLocation.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, XTDiagnosticLevel) {
    XTDiagnosticLevelNote,
    XTDiagnosticLevelWarning,
    XTDiagnosticLevelError,
};

/****************************************************************************\
|* Warning categories. Each suppressible warning tags itself with
|* one of these so the user can silence a class of diagnostic via
|* `-Wno-<category>` on the command line. `XTWarnNone` is the
|* opt-out used by warnings that must always fire (e.g. explicit
|* `#warning` directives, which reflect user intent).
\****************************************************************************/
typedef NS_ENUM(NSInteger, XTWarningCategory) {
    XTWarnNone,              // non-suppressible
    XTWarnEscape,            // -Wno-escape
    XTWarnClassInit,         // -Wno-class-init
    XTWarnUnknownAnnotation, // -Wno-unknown-annotation
    XTWarnUnknownPragma,     // -Wno-unknown-pragma
    XTWarnPrintfFormat,      // -Wno-printf-format
    XTWarnUnownedBound,      // -Wno-unowned-bound — an `unowned:` bound method
                             // (`^`) bound to an ARC object's method: the
                             // author asserted the receiver outlives the
                             // field, and if that's wrong NOTHING can catch
                             // it (`if (h)` tests the code word, which stays
                             // valid). Use `weak:` unless the lifetime is
                             // genuinely guaranteed.
    XTWarnCloakedTransitive, // -Wno-cloaked-transitive — stage 4c: downgrade
                             // transitive :cloaked errors to warnings so
                             // programs that silently worked pre-4c can
                             // still build while their authors refactor.
    XTWarnUnreachableCatch,  // -Wno-unreachable-catch — a `catch` arm shadowed
                             // by an earlier, broader one. Appended: inserting
                             // mid-enum renumbers the rest.
    XTWarnPackedAlign,       // -Wno-packed-align — a `:packed` struct field at
                             // an offset a strict-alignment target (m68k, arm9
                             // 64-bit pairs) may fault on when accessed whole.
    XTWarnComment,           // -Wno-comment — a `/*` inside a block comment.
                             // Comments do NOT nest, so the first `*/` closes
                             // and the rest is parsed as code; the error that
                             // follows points at prose and reads as nonsense.
    XTWarnCovariantReturn,   // -Wno-covariant-return — a method declares the
                             // return type it INHERITED where it could
                             // declare its own. Legal, but it discards what
                             // it knows, and an inherited `Object*` on a
                             // class used with a type argument is read as
                             // that class's element type (private:docs/bugs/051,055).
    XTWarnRangeInitCount,    // -Wno-range-init-count — a range initialiser
                             // that does not fill its array. The tail
                             // zero-fills either way, as a short `{ … }` list
                             // does; this says the counts disagree, because
                             // `u8 a[10] = 0..9;` looks exact and is not
                             // (`..` excludes its end). Appended: inserting
                             // mid-enum renumbers the rest.
    XTWarnUnguardedAction,   // -Wno-unguarded-action — a `^` called without
                             // having been tested since its last assignment.
                             // A stored `^` never retains its receiver and
                             // goes falsy when the receiver dies (bound-
                             // methods.md §6), so `if (f) f()` is the
                             // contract exactly as it is for a null function
                             // pointer. Calling unguarded dispatches through
                             // a nulled receiver.
    XTWarnToolchainFallback, // -Wno-toolchain-fallback — the build was
                             // completed by the SYSTEM toolchain (clang,
                             // mingw) instead of the in-house one. Loud by
                             // default and deliberately so: a quiet fallback
                             // hid a dead win64 linker for two weeks (#1083
                             // regenerated the runtime for the wrong target,
                             // and every build still "succeeded"). Suppress
                             // it only when falling back ON PURPOSE.
    XTWarnReturnType,        // -Wno-return-type — a non-void function whose
                             // body can reach its closing brace without
                             // returning. The body lowers to `Unreachable`, so
                             // the program TRAPS at run time with no message;
                             // this names the function at compile time instead.
                             // The missing `return` is the author's slip, and
                             // it reads as a memory fault at run time.
    XTWarnParScatter,        // -Wno-par-scatter — a `par` block writes a buffer
                             // at an index that is not k*i + c in the work
                             // item's index (a scatter, `b[idx[i]] = …`), so
                             // the compiler cannot prove two items never write
                             // the same element. If they can, the result
                             // depends on which item runs last.
    XTWarnParAuto,           // -Wno-par-auto — a loop --par-style=auto made a `par`
                             // block of runs serially after all: its work items
                             // are not independent, or no par form can run it,
                             // and an auto block is demoted rather than refused.
    XTWarnParGpu,            // -Wno-par-gpu — on a target with a GPU, a `par`
                             // block that cannot run there, and why: it runs
                             // on the CPU's threads instead, which a reader
                             // expecting the GPU would otherwise only find by
                             // timing it.
    XTWarnRetainCycle,       // -Wno-retain-cycle — a class whose strong class-pointer
                             // fields lead back to itself (sema, whole program)
    XTWarnValueCopy,         // -Wno-value-copy — a stack instance copied field by
                             // field (`T c = a;`, a by-value parameter or
                             // return) of a class with an init() or dealloc()
                             // and no Copying: init() does not run for the
                             // copy, and dealloc() runs for both.
    XTWarnCtDivision,        // -Wno-ct-division — a divide or remainder by a
                             // value in a `:constantTime` function (#1040)
    XTWarnAsmClobbers,       // -Wno-asm-clobbers — an asm block with a clobbers
                             // list names a callee-saved register it omits (#834)
    XTWarnParFields,         // -Wpar-fields — the fields each block's arrays of
                             // structs read and write (#146). A report, off
                             // unless asked for, and not in the -Wno- list (as
                             // the port's)
    XTWarnSecretCopy,        // -Wno-secret-copy — a secret number copied where
                             // it is not secret: a plain local, field, global,
                             // array element or parameter, or the result of a
                             // function that is not `secret:` (#1605)
    XTWarnSecretTiming,      // -Wno-secret-timing — a branch, an index or a
                             // divisor computed from a secret, outside a
                             // `:constantTime` function: its timing can
                             // reveal the secret (#1605)
    XTWarnGetterInTarget,    // -Wno-getter-in-target — an assignment's target
                             // reads a field through its getter on the way to
                             // the member written: the write goes into what
                             // the getter returns (#2134)
};

/****************************************************************************\
|* String ↔ category conversion for CLI parsing and error messages.
\****************************************************************************/
/****************************************************************************\
|* Return the kebab-case name for a warning category (e.g. "escape").
|* @param cat  The warning category enum value.
|* @return  The category name string, or empty string for XTWarnNone.
\****************************************************************************/
NSString* XTWarningCategoryName(XTWarningCategory cat);
/****************************************************************************\
|* Look up a warning category by its kebab-case name.
|* @param name  The category name (e.g. "escape").
|* @return  The matching enum value, or XTWarnNone if unrecognised.
\****************************************************************************/
XTWarningCategory XTWarningCategoryFromName(NSString* name);
/****************************************************************************\
|* Return the list of all known warning category names.
|* @return  An array of kebab-case name strings.
\****************************************************************************/
NSArray<NSString*>* XTWarningCategoryAllNames(void);

@interface XTDiagnostic : NSObject

@property(nonatomic, readonly) XTDiagnosticLevel level;
@property(nonatomic, readonly) NSString* message;
@property(nonatomic, readonly) XTSourceLocation* location;

/****************************************************************************\
|* Initialise a diagnostic record with level, message, and source location.
|* @param level     The severity (note, warning, or error).
|* @param message   The human-readable diagnostic text.
|* @param location  The source location where the diagnostic occurred.
|* @return  An immutable diagnostic record.
\****************************************************************************/
- (instancetype)initWithLevel:(XTDiagnosticLevel)level
                      message:(NSString*)message
                     location:(XTSourceLocation*)location NS_DESIGNATED_INITIALIZER;

@end

@interface XTDiagnosticEngine : NSObject

@property(nonatomic, readonly) NSArray<XTDiagnostic*>* diagnostics;
@property(nonatomic, readonly) BOOL hasFatalError;
@property(nonatomic, readonly) NSUInteger errorCount;
@property(nonatomic, readonly) NSUInteger warningCount;

/****************************************************************************\
|* Register source text for a file so diagnostics can show the offending line.
\****************************************************************************/
- (void)registerSource:(NSString*)source forFile:(NSString*)filename;

/****************************************************************************\
|* Emit an informational note diagnostic.
|* @param message   The note text.
|* @param location  The source location to associate with the note.
\****************************************************************************/
- (void)emitNote:(NSString*)message at:(XTSourceLocation*)location;
/****************************************************************************\
|* Emit a non-categorised warning. Only use this for diagnostics
|* the user cannot suppress (explicit `#warning` directives).
\****************************************************************************/
- (void)emitWarning:(NSString*)message at:(XTSourceLocation*)location;
/****************************************************************************\
|* Emit a categorised warning. Dropped silently if the category is
|* in the suppressed set (`-Wno-<name>` on the CLI).
\****************************************************************************/
- (void)emitWarning:(NSString*)message
           category:(XTWarningCategory)category
                 at:(XTSourceLocation*)location;
/****************************************************************************\
|* Emit an error diagnostic and set the fatal error flag.
|* @param message   The error text.
|* @param location  The source location where the error occurred.
\****************************************************************************/
- (void)emitError:(NSString*)message at:(XTSourceLocation*)location;
/****************************************************************************\
|* Emit a fatal error diagnostic. Currently equivalent to emitError:.
|* @param message   The error text.
|* @param location  The source location where the error occurred.
\****************************************************************************/
- (void)emitFatalError:(NSString*)message at:(XTSourceLocation*)location;

/****************************************************************************\
|* Reading one stretch of the program two ways and keeping one (an operator a
|* class defines whose characters also read the old way): the diagnostics so
|* far, to come back to; the errors since such a mark; dropping everything
|* since it; taking what came since it out, to be put back with -restore:.
\****************************************************************************/
- (NSUInteger)mark;
- (NSUInteger)errorCountSince:(NSUInteger)mark;
- (void)rollbackTo:(NSUInteger)mark;
- (NSArray<XTDiagnostic*>*)takeSince:(NSUInteger)mark;
- (void)restore:(NSArray<XTDiagnostic*>*)taken;

/****************************************************************************\
|* Suppress a warning category. Subsequent categorised warnings in
|* that category are dropped before they're added to the diagnostic
|* list (so they don't count against `warningCount`).
\****************************************************************************/
- (void)suppressWarningCategory:(XTWarningCategory)category;

/****************************************************************************\
|* Query whether a warning category is currently suppressed. Used by sema
|* Pass C (:cloaked transitive-safety validator) to decide whether to
|* emit the stage-4c diagnostic as an error (default) or as a warning
|* (when -Wno-cloaked-transitive is in effect) — the flag is a
|* migration escape hatch, not a silencer.
\****************************************************************************/
- (BOOL)isWarningCategorySuppressed:(XTWarningCategory)category;

/****************************************************************************\
|* Print all diagnostics to stderr in clang style:
|*   filename:line:col: error: message
|*     source line
|*     ~~~^~~~
\****************************************************************************/
- (void)printAll;

/****************************************************************************\
|* Clear all stored diagnostics (used between pipeline stages in tests).
\****************************************************************************/
- (void)clear;

/****************************************************************************\
|* Drop every diagnostic after the first `count` (the front end starting a
|* unit again: --par-style=auto importing the par runtime).
\****************************************************************************/
- (void)truncateToCount:(NSUInteger)count;

/****************************************************************************\
|* As truncateToCount:, with the fatal flag set back to `fatal` (the parser
|* taking back a parse of a loop it parses again: --par-style=auto).
\****************************************************************************/
- (void)truncateToCount:(NSUInteger)count fatal:(BOOL)fatal;

/****************************************************************************\
|* Move every diagnostic from index `from` on to index `to` (to <= from),
|* keeping their order: a loop's -Wpar-auto warnings go before the
|* diagnostics of its body.
\****************************************************************************/
- (void)moveDiagnosticsFrom:(NSUInteger)from to:(NSUInteger)to;
// The warnings from `mark` on ahead of the errors and notes, each in order.
- (void)warningsFirstFrom:(NSUInteger)mark;

/****************************************************************************\
|* A declaration a library keeps to itself (#1674): its name, the standard-
|* library file that declares it and the library. The first library noted
|* keeps a name. An error that names it says which file to import.
\****************************************************************************/
+ (void)noteHiddenName:(NSString*)name file:(NSString*)file library:(NSString*)library;

/****************************************************************************\
|* An error naming Number ("Undefined identifier 'Number'", "Unknown type
|* 'Number'", "Unknown parent class 'Number' ...") ending with
|* ": Number is in Number.xc, which libSCLib uses privately; #import
|* "Number.xc" to use it here" when Number is such a name; any other
|* message as it is. As the port's IfaceImport.withHint.
\****************************************************************************/
+ (NSString*)withHiddenHint:(NSString*)message;

@end

NS_ASSUME_NONNULL_END
