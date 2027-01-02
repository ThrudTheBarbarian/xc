// XTIRLowering.h — AST → newIR lowering for the trivial subset.
//
// Subset:
//   - Free functions with integer/bool params and integer/bool/void return.
//   - Integer arithmetic, bitwise, comparison.
//   - Function-local SSA-only variables (no AddrOf, no globals).
//   - if / if-else / while / return.
//   - Direct calls to in-module free functions (CallConv::Standard).
//   - Integer literals.
//
// Out-of-scope features emit a diagnostic and abort lowering for that
// function — the IR is never silently wrong.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class XTIRModule;
@class XTProgramNode;
@class XTDiagnosticEngine;

@interface XTIRLowering : NSObject

+ (nullable XTIRModule*)lowerProgram:(XTProgramNode*)program
                          moduleName:(NSString*)name
                         diagnostics:(XTDiagnosticEngine*)diag;

// nativeVarargs: the target uses the native AAPCS va_list (arm9) rather than the
// $04B0 pack buffer — so a variadic call marshals its tail per the C ABI and
// va_start yields a real va_list (which a variadic xtc fn can hand to libc
// vprintf). NO on every other target (they keep the pack buffer).
+ (nullable XTIRModule*)lowerProgram:(XTProgramNode*)program
                          moduleName:(NSString*)name
                         diagnostics:(XTDiagnosticEngine*)diag
                       nativeVarargs:(BOOL)nativeVarargs;

// boundsCheck: -fbounds-check. Emit a runtime bounds check at every subscript.
// A DEBUG mode — never shipped enabled — so it optimises for a small site and a
// useful report, not for speed.
+ (nullable XTIRModule*)lowerProgram:(XTProgramNode*)program
                          moduleName:(NSString*)name
                         diagnostics:(XTDiagnosticEngine*)diag
                       nativeVarargs:(BOOL)nativeVarargs
                         boundsCheck:(BOOL)boundsCheck;

/****************************************************************************\
|* Dispatch protocols through a per-class ITABLE (ProtoDispatch/ProtoLoad)
|* instead of a slot in the flat program-global vtable numbering. On for targets
|* that can be linked as multiple modules (arm9), where a global slot number is
|* unachievable. Mirrors XTSemanticAnalyzer.itableProtocols; see
|* private:docs/Design/protocol-slot-collisions.md.
\****************************************************************************/
+ (void)setItableProtocols:(BOOL)on;

/****************************************************************************\
|* -g: stamp each statement's source location on the instructions lowered for
|* it (through +[XTIRDbgLoc setCurrent:]), for the back end's line tables. Off,
|* no instruction carries a location and the IR text is unchanged.
\****************************************************************************/
+ (void)setDebugInfo:(BOOL)on;
// x86-64 Linux: a zero-filled global array may pass 4 GB (#646).
+ (void)setLargeData:(BOOL)on;
// The target zeroes a function's frame before it returns (#1605): every
// target but xt6502.
+ (void)setFrameScrub:(BOOL)on;
+ (BOOL)debugInfo;
+ (BOOL)itableProtocols;

/****************************************************************************\
|* Race-free static-init once (private:docs/Design/threading.md §9.5). -1 = decide per
|* module — on exactly when the program declares the thread-spawn primitive —
|* 0/1 = forced by -fno-thread-safe-arc / -fthread-safe-arc. Gated because a
|* single-threaded program should pay nothing: same instruction stream as
|* before, so the corpus and the self-hosting differentials do not move.
\****************************************************************************/
+ (void)setThreadSafeStatics:(int)mode;
// The state this unit shares with another image (#1696): its classes'
// static-init guards take the threaded protocol.
+ (void)setSharedStatics:(nullable NSSet<NSString*>*)names;
// An executable of xc alone that imports no library but xcc's runtime (#15):
// main's prologue calls Par.markPure when the program has it.
+ (void)setPureProgram:(BOOL)on;
+ (void)setParLockCpu:(BOOL)on;
+ (void)setCheckFreed:(BOOL)on;
+ (int)threadSafeStatics;

// How C passes a _Float16 or __bf16 on the target (XTTarget.cPackCarrier):
// "F32", "U32", or "" where its C has neither type.
+ (void)setCPackCarrier:(NSString*)carrier;

+ (void)setVtableConforms:(BOOL)on;
+ (BOOL)vtableConforms;

// Runtime-ancestry vtables (parent link at entry 0 + walking downcast). ON for the
// cross-`.so` backends (arm9/arm64/x86_64/win64); OFF for xt6502/m68k, which keep the
// compile-time-subtree downcast and a parent-free vtable.
+ (void)setVtableAncestry:(BOOL)on;
/// The target row's compact-objects field (compact-object-header.md).
+ (void)setCompactObjects:(BOOL)on;
+ (void)setTaggedElems:(BOOL)on;
/// The back end emits the Crypto framework's kernels (arm64; #1794).
+ (void)setCryptoKernels:(BOOL)on;
+ (void)setClassArrayPointers:(BOOL)on;
+ (BOOL)vtableAncestry;

@end

NS_ASSUME_NONNULL_END
