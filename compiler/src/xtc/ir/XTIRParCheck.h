#import <Foundation/Foundation.h>

@class XTIRModule;
@class XTClassDeclNode;
@class XTDiagnosticEngine;
@class XTIRType;
@class XTIRFunction;

NS_ASSUME_NONNULL_BEGIN

// The `par` subset check (par-blocks.md §2). Every `par` block's kernel — the
// `run` method of the class the parser made for it, `ParImpl$<n>` — and every
// function it calls, transitively, must be something a GPU can run: no heap
// allocation or ARC'd values, no dynamic calls, no recursion, no varargs, I/O
// or other code outside the program, no inline assembly, and no writes to
// globals other than elements of a global array (a buffer). The rule holds on
// every target, the CPU included, so a block that builds today builds for a
// GPU later. One error per block, at the block, naming the construct.
@interface XTIRParCheck : NSObject

// Whether blocks also get their GPU source (§6), set by the driver: Metal for
// an Apple arm64 target, PTX for win64. Elsewhere each block's gpuSource() is "".
// -Wpar-fields (#146): the struct each module layout is, by layout index:
// [struct name, its field names...]. Set by the lowering before checkModule:.
+ (void)setStructNames:(nullable NSDictionary<NSNumber*, NSArray<NSString*>*>*)names;
+ (void)setEmitsMetal:(BOOL)on;
+ (void)setEmitsPTX:(BOOL)on;
+ (void)setEmitsSPIRV:(BOOL)on;
// -fbounds-check (full or light): --par-style=auto keeps a loop that checks
// its subscripts a loop.
+ (void)setBoundsCheck:(BOOL)on;
/// After checkModule: the module has blocks, all made by --par-style=auto, and
/// every one was demoted to a serial run, so the unit needs no par runtime
/// (#1709). Mirrored in the port.
+ (BOOL)allAutoDemoted;
+ (void)setEmitsWGSL:(BOOL)on;
/// Library effect summaries (#1589), set by the driver before the lowering:
/// an imported function's symbol -> the marker its library defines while the
/// function stays pure (nil for none), and the input path, which names this
/// module's load-time reference function. A par block may call such a
/// function; it then keeps the CPU, and the module refers to the marker at
/// load. Mirrored in the port (Lower.setPureImports).
+ (void)setPureImports:(nullable NSDictionary<NSString*, NSString*>*)imports tag:(nullable NSString*)tag;
/// After checkModule: the module's functions whose results depend on their
/// arguments' values alone (#1589), by name, for a library's interface. As
/// the port's libPureFns.
+ (NSSet<NSString*>*)pureFunctionsIn:(XTIRModule*)module;
/// Own-index writers (#1774), set by the driver before the lowering: an
/// imported function's symbol -> the marker its library defines while the
/// function writes through its pointer arguments only at the element its
/// index argument names, and symbol -> those pairs (pointer argument, index
/// argument), flat. nil for none. A lifted loop may call such a function; its
/// accesses are then placed as the block's own, the block keeps the CPU, and
/// the module refers to the marker at load. Mirrored in the port
/// (Lower.setOwnIdxImports).
+ (void)setOwnIdxImports:(nullable NSDictionary<NSString*, NSString*>*)markers
                    sums:(nullable NSDictionary<NSString*, NSArray<NSNumber*>*>*)sums;
/// After checkModule: the module's own-index writers that are not pure
/// (#1774), by name, each with its pairs, for a library's interface. As the
/// port's libOwnIdxFns.
+ (NSDictionary<NSString*, NSArray<NSNumber*>*>*)ownIndexFunctionsIn:(XTIRModule*)module;

// NO when a block broke a rule; each such block has an error in `diag`.
+ (BOOL)checkModule:(XTIRModule*)module
         classDecls:(NSDictionary<NSString*, XTClassDeclNode*>*)classDecls
        diagnostics:(XTDiagnosticEngine*)diag;

@end

@class XTIRInsn;
@class XTIRValue;
// f4 (step F4): the lowering notes each ElementAddr it forms for an f4 array
// element (the address of its byte) with the element index it came from; the
// par check reads it back to test the element, not the byte. nil for any
// other instruction.
void XTIRF4NoteElement(XTIRInsn* ea, XTIRValue* idx);
XTIRValue* _Nullable XTIRF4ElementIndex(XTIRInsn* ea);

// The word a kernel holds an array of structs of type t in: the struct's one
// number type when its fields are all that type, packed; else an unsigned
// word as wide as its widest field, up to 32 bits. nil when a field is not a
// number or t is not a struct.
XTIRType* _Nullable XTParWordOf(XTIRType* _Nullable t);

// A kernel copy's arrays of structs (a global's, or a captured pointer's) as
// arrays of those words, its fields read and written in words. The reason an
// array was left as it was, when one is worth a warning, else nil.
NSString* _Nullable XTParWordStructs(XTIRFunction* f);
// The word rewrite with, given `slices`, the slice rewrite first (#146): the
// sliced copy's arrays of structs used by fields alone, one buffer a field;
// `slices` gets the header words (slice=... sliced).
NSString* _Nullable XTParStructsRewrite(XTIRFunction* f, NSMutableString* _Nullable slices);

// Is a call to this callee one of the maths a GPU has built in? Only when it
// is spelled as one: Math's methods, the _xm_ helpers, or a C maths library
// name. A function of the program called `max` is the program's (#336: a
// kernel called Metal's max in its place).
BOOL XTIRParIsMathCallee(NSString* callee);
NSString* XTIRParDetMathName(NSString* callee, XTIRType* rt);

// A comparison of a bool with a constant other than 0 or 1, as a narrowing
// cast of the bool leaves it (in `(u8)(x != y) < (u8)100` the cast is no
// instruction): the result, 1 or 0, as the bool is 0 or 1 and never the
// constant. -1 for any other comparison. t is the compared operands' type.
int XTIRParBoolImmCompare(XTIRInsn* i, XTIRType* _Nullable t);

// The integer type an integer comparison with a bool operand compares in (a
// narrowing cast of a comparison's result is no instruction, so in
// `(u8)(x != y) == (u8)z` the kernel compares a bool with a u8): the other
// operand's type, or u32 for two bools compared by order, or the constant's
// type for a bool compared by order with 0 or 1. The bool operand then takes
// its 0 or 1 in that type. nil when no operand is a bool, or for a comparison
// of bools by equality, which the kernel makes between bools. t0 and t1 are
// the operands' types, nil for a constant.
XTIRType* _Nullable XTIRParBoolCompareType(XTIRInsn* i, XTIRType* _Nullable t0, XTIRType* _Nullable t1);

NS_ASSUME_NONNULL_END
