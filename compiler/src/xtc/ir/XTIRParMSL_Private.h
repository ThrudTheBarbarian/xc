#import "XTIRParMSL.h"
#import "XTIRModule.h"
#import "XTIRFunction.h"
#import "XTIRBlock.h"
#import "XTIRInsn.h"
#import "XTIROperand.h"
#import "XTIRValue.h"
#import "XTIRType.h"
#import "XTIRLayout.h"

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
};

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
@property(nonatomic) NSMutableDictionary<NSString*, NSNumber*>* blockIndex;
@property(nonatomic) NSMutableDictionary<NSNumber*, NSNumber*>* ordinal; // value -> its name's number
@property(nonatomic) BOOL failed;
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
