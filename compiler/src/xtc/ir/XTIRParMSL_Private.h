#import "XTIRParMSL.h"
#import "XTIRModule.h"
#import "XTIRFunction.h"
#import "XTIRBlock.h"
#import "XTIRInsn.h"
#import "XTIROperand.h"
#import "XTIRValue.h"
#import "XTIRType.h"
#import "XTIRLayout.h"
#import "XTIRSymbol.h"

NS_ASSUME_NONNULL_BEGIN

// The GPU kernel printers' shared state and analysis: XTIRParMSL.m prints
// Metal, XTIRParPTX.m (a category) prints PTX from the same analysis.

// Where a pointer value points: the thread's copy of the block object, or a
// device buffer (a captured array).
typedef NS_ENUM(uint8_t, XTParSpace) {
    XTParSpaceNone,
    XTParSpaceThread,
    XTParSpaceDevice,
    XTParSpaceConstant,   // a :constant capture: read-only, broadcast (Metal `constant`)
    XTParSpaceTable,      // a read-only global table embedded in the kernel's constant data (helpers)
};

// Whether a read-only table's elements are of type t: integers (not bool) and
// float (not double: the GPUs' printers refuse it for globals already).
static inline BOOL parTableElem(XTIRType* t)
    {
    if (!t || t.kind == XTIRTypeKindBool || t.kind == XTIRTypeKindF64)
        return NO;
    return XTIRTypeKindIsInteger(t.kind) || t.kind == XTIRTypeKindF32;
    }

// A read-only table of this many bytes or more is bound as a read-only
// storage buffer on SPIR-V and WGSL, not embedded (#2161): a per-workgroup
// copy indexed at random was 2x slower on RADV and 12x on WebGPU at 1024
// entries (measured).
static const uint64_t kParTableBufBytes = 1024;

// A read-only table's element bytes from its symbol's static initialiser (zeros
// past it): little-endian, `width` bytes at `index`. Shared by the printers.
static inline uint64_t parTableBits(XTIRSymbol* g, uint64_t index, uint32_t width)
    {
    NSData* d = g.initialBytes;
    const uint8_t* p = d.bytes;
    NSUInteger len = d.length;
    uint64_t off = index * (uint64_t)width;
    uint64_t v = 0;
    for (uint32_t k = 0; k < width && k < 8; k++)
        if (off + k < len)
            v |= (uint64_t)p[off + k] << (8 * k);
    return v;
    }

@interface XTIRParMSL ()
@property(nonatomic) XTIRModule* module;
@property(nonatomic) XTIRFunction* fn;
@property(nonatomic) XTIRLayout* objLayout;
@property(nonatomic) NSMutableDictionary<NSNumber*, XTIRInsn*>* def;
@property(nonatomic) NSMutableDictionary<NSNumber*, NSNumber*>* space;     // value -> XTParSpace
@property(nonatomic) NSMutableDictionary<NSNumber*, NSNumber*>* bufferOf;  // value -> field index
@property(nonatomic) NSMutableIndexSet* bufferFields;
@property(nonatomic) NSMutableIndexSet* reductionFields;
// Globals the kernel uses (each an AddrOf of a data global), in the order
// first seen: each is a device buffer, named in the header line so the
// runtime can ask the block for its address and size (gpuGlobal).
@property(nonatomic) NSMutableArray<NSString*>* globals;
@property(nonatomic) NSMutableDictionary<NSNumber*, NSString*>* globalOf; // value -> global name
// Read-only tables a helper reads (helpers only): data globals no function in
// the module writes or lets its address escape, whose values the kernel then
// embeds as constant data instead of the host binding a buffer. Shared with the
// helpers the kernel prints; a table's index in the list names it tbl_<k>.
@property(nonatomic) NSMutableArray<NSString*>* tables;
@property(nonatomic) NSMutableDictionary<NSNumber*, NSString*>* tableOf; // AddrOf value -> table name
@property(nonatomic) NSMutableDictionary<NSString*, NSNumber*>* blockIndex;
@property(nonatomic) NSMutableDictionary<NSNumber*, NSNumber*>* ordinal; // value -> its name's number
@property(nonatomic) BOOL failed;
@property(nonatomic) BOOL allowF64Locals;   // PTX prints a helper's local double arrays
// Structured control flow (planStructure).
@property(nonatomic) NSArray<NSArray<NSNumber*>*>* succ;
@property(nonatomic) NSArray<NSNumber*>* rpoIndex;
@property(nonatomic) NSArray<NSNumber*>* fwdPreds;
@property(nonatomic) NSMutableDictionary<NSNumber*, NSMutableIndexSet*>* loopOf;
@property(nonatomic) NSMutableDictionary<NSNumber*, NSNumber*>* loopExit;
@property(nonatomic) NSArray<NSNumber*>* ipdom;
// Helpers (functions the kernel calls, transitively): printed once each, in
// the order they finish, so a callee is always defined before its caller.
@property(nonatomic) BOOL helperMode;
// The block's goal is speed: fast maths, and approximate sin, cos, exp, ln
// and pow, are allowed.
@property(nonatomic) BOOL fast;
// The static-init guard of a class the kernel calls (Math, say): its flag,
// its init function and its static data, by the AddrOf value naming each
// (YES for the flag). The host ran every init before the block started, so
// the flag reads as done (2) and the rest prints nothing.
@property(nonatomic, readonly) NSMutableDictionary<NSNumber*, NSNumber*>* sinitOf;
// A divide-by-zero site (`file:line:col`, the AddrOf of its string) whose only
// user is the `_xt_div_zero` call, by value. The kernel prints nothing for it,
// and the call becomes a store to the flag word, which the host reads after
// the dispatch. usesDz says the kernel has one. As the port.
@property(nonatomic, readonly) NSMutableDictionary<NSNumber*, NSString*>* dzSites;
// The sites in the order they are met: site k's flag word is xflag[k] (#1926).
@property(nonatomic, readonly) NSMutableArray<NSNumber*>* dzOrder;
- (NSInteger)dzIndexOf:(XTIRValueId)v;
- (NSString*)dzList;
@property(nonatomic) BOOL usesDz;
// The sites' file, for the header's `dz=<file>`: the block's own (a helper's
// divide keeps the block on the CPU).
@property(nonatomic, copy, nullable) NSString* dzFile;
// A work item's own array (`float a[64];` in the body, a pinned frame value):
// the AddrOf's value -> the pinned value it names. Each is declared in the
// kernel as `thread <elem> loc_<k>[<count>];`, k in the order first met.
@property(nonatomic, readonly) NSMutableDictionary<NSNumber*, NSNumber*>* localOf;    // AddrOf value -> k
@property(nonatomic, readonly) NSMutableDictionary<NSNumber*, NSNumber*>* localIndex; // pinned value -> k
@property(nonatomic, readonly) NSMutableDictionary<NSNumber*, NSString*>* localDecl;  // k -> its declaration
@property(nonatomic, readonly) NSMutableDictionary<NSNumber*, NSNumber*>* localBytes; // k -> its size in bytes
@property(nonatomic, readonly) NSMutableDictionary<NSNumber*, XTIRType*>* localElem;  // k -> its element type
// Why the kernel could not be printed, for the par-gpu warning: the first
// reason met, phrased to follow "because" ("it calls Math.sin, which …").
@property(nonatomic, nullable) NSString* why;
@property(nonatomic) NSMutableArray<NSString*>* helperText;
@property(nonatomic) NSMutableSet<NSString*>* helperNames;
// PTX: each helper's printed .func, to inline at every call (bug 645); the
// helpers a call reached while still being printed (recursion), which keep a
// real .func; and the count of inlined bodies, for unique names.
@property(nonatomic) NSMutableDictionary<NSString*, NSString*>* helperBodies;
@property(nonatomic) NSMutableSet<NSString*>* helperCalled;
@property(nonatomic) NSMutableArray<NSNumber*>* inlineSerial;
// Each reduction field's operator (+ * & | ^ min max), by field index, from
// the block's gpuSource placeholder (bug 645). A printer that has them all
// combines the reductions on the device; nil keeps the per-thread partials.
@property(nonatomic, nullable) NSDictionary<NSNumber*, NSString*>* redOps;
// An array reduction in the Metal kernel (arrayCheck): the loads of its
// array's pointer (value -> field index), the element addresses taken from
// them, the loads and operations an update's atomic replaces (printed as
// nothing), each value's uses, and the fields whose arrays the kernel binds.
@property(nonatomic) NSMutableDictionary<NSNumber*, NSNumber*>* arrOf;
@property(nonatomic) NSMutableDictionary<NSNumber*, NSNumber*>* arrEl;
@property(nonatomic) NSMutableSet<NSNumber*>* arrSkip;
@property(nonatomic) NSMutableDictionary<NSNumber*, NSNumber*>* arrUses;
@property(nonatomic) NSMutableIndexSet* arrUsed;
@end

@interface XTIRParMSL (Analysis)
- (nullable XTIRType*)typeOf:(XTIRValueId)v;
// The symbol and array layout of a read-only table by name (nil if none).
- (nullable XTIRSymbol*)tableSymbolNamed:(NSString*)name layout:(XTIRLayout* _Nullable* _Nullable)layoutOut;
// Add to `globals` every read-only table of kParTableBufBytes or more that a
// helper this kernel calls, transitively, reads (#2161). SPIR-V and WGSL call
// it before their buffers are declared, so the table is a storage buffer.
- (void)addLargeHelperTables;
- (NSString*)name:(XTIRValueId)v;
- (NSInteger)selfFieldOf:(XTIROperand*)op;
- (BOOL)analyse;
// The structure plan, shared with the SPIR-V printer.
- (BOOL)planStructure;
- (NSUInteger)indexOf:(XTIRBlock*)b;
- (void)because:(NSString*)why;
- (NSString*)whyFor:(XTIRInsn*)i ptx:(BOOL)ptx;
- (NSString*)callFailed:(NSString*)callee helper:(nullable XTIRParMSL*)h;
// Whether a store is an array reduction's update a[k] = a[k] op x: its field,
// the load and operation it replaces, and x (shared with the PTX printer).
- (BOOL)arrMatch:(XTIRInsn*)st field:(NSInteger*)fk load:(XTIRValueId*)ldv op:(XTIRValueId*)binv
               x:(XTIROperand* _Nullable* _Nullable)x;
// A min or max array reduction's store, its field and value (#143).
- (BOOL)arrMinMaxStore:(XTIRInsn*)st field:(NSInteger*)fk x:(XTIROperand* _Nullable* _Nullable)x;
- (BOOL)arrSigned:(NSInteger)k;
@end

NS_ASSUME_NONNULL_END
