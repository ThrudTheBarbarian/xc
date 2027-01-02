#import "XTIRParMSL_Private.h"
#import "XTIRParCheck.h"
#import "XTIROpcode.h"
#import "XTIRSymbol.h"
#import "XTIRSupport.h"

// A `par` block's kernel as a SPIR-V module, for Vulkan (par-spirv-wgsl.md):
// the same kernel and the same header line as the Metal and PTX printers,
// from the same analysis, as binary words.
//
// Vulkan's logical addressing cannot reinterpret bytes, so where Metal copies
// the block object into a byte array, this kernel declares the fields it uses
// as a struct (each member at its byte offset), reads it from binding 0 and
// works on a Function-storage copy. Captured arrays, globals and reduction
// partials are storage buffers at bindings 1.., in the header's order; the
// span (lo, hi, per) is push constants.
//
// Control flow is the dispatch loop: one OpLoopMerge loop around an OpSwitch
// on the block number, every SSA value a Function-storage variable, every
// phi a parallel copy on its edge. It is valid structured SPIR-V for any CFG,
// and the drivers' compilers promote the variables to registers.
//
// Pointers are not values in logical addressing: each pointer SSA value is a
// recipe (a base variable and an access chain), resolved at its load or store.
//
// Exactness: Vulkan rounds OpFAdd, OpFSub and OpFMul correctly (and, in a
// block whose goal is accuracy, each carries NoContraction, so no driver fuses
// a multiply into the add after it) but not
// OpFDiv or square roots, and has no precise sin, cos, exp, log or pow. A
// block whose goal is accuracy and that uses one stays on the CPU; one whose
// goal is speed takes the GPU's version.
//
// 8- and 16-bit values and bools in memory, exactly, on any Vulkan device (no
// 8/16-bit storage extension), as WGSL has to: an array of them is bound as an
// array of 32-bit words; a load reads its word and shifts and masks; a store
// clears its bits with OpAtomicAnd and sets them with OpAtomicOr on the word,
// because the work item next door may be writing the other bytes of the same
// word, and those updates commute. A captured narrow value is read from the
// 32-bit word of the argument block that holds it.

// SPIR-V opcodes and enumerants used here.
enum
{
    SpvOpExtInstImport = 11, SpvOpExtInst = 12, SpvOpMemoryModel = 14, SpvOpEntryPoint = 15,
    SpvOpExecutionMode = 16, SpvOpCapability = 17, SpvOpTypeVoid = 19, SpvOpTypeBool = 20,
    SpvOpTypeInt = 21, SpvOpTypeFloat = 22, SpvOpTypeVector = 23, SpvOpTypeRuntimeArray = 29,
    SpvOpTypeStruct = 30, SpvOpTypePointer = 32, SpvOpTypeFunction = 33, SpvOpConstantTrue = 41,
    SpvOpConstantFalse = 42, SpvOpConstant = 43, SpvOpFunction = 54, SpvOpFunctionParameter = 55,
    SpvOpFunctionEnd = 56, SpvOpFunctionCall = 57, SpvOpVariable = 59, SpvOpLoad = 61, SpvOpStore = 62,
    SpvOpAccessChain = 65, SpvOpDecorate = 71, SpvOpMemberDecorate = 72, SpvOpCompositeExtract = 81,
    SpvOpConvertFToU = 109, SpvOpConvertFToS = 110, SpvOpConvertSToF = 111, SpvOpConvertUToF = 112,
    SpvOpUConvert = 113, SpvOpSConvert = 114, SpvOpFConvert = 115, SpvOpBitcast = 124,
    SpvOpSNegate = 126, SpvOpFNegate = 127, SpvOpIAdd = 128, SpvOpFAdd = 129, SpvOpISub = 130,
    SpvOpFSub = 131, SpvOpIMul = 132, SpvOpFMul = 133, SpvOpUDiv = 134, SpvOpSDiv = 135, SpvOpFDiv = 136,
    SpvOpUMod = 137, SpvOpSRem = 138, SpvOpLogicalEqual = 164, SpvOpLogicalNotEqual = 165,
    SpvOpLogicalOr = 166, SpvOpLogicalAnd = 167, SpvOpLogicalNot = 168, SpvOpSelect = 169, SpvOpIEqual = 170,
    SpvOpSpecConstantFalse = 49, SpvDecSpecId = 1,
    SpvOpINotEqual = 171, SpvOpUGreaterThan = 172, SpvOpSGreaterThan = 173, SpvOpUGreaterThanEqual = 174,
    SpvOpSGreaterThanEqual = 175, SpvOpULessThan = 176, SpvOpSLessThan = 177, SpvOpULessThanEqual = 178,
    SpvOpSLessThanEqual = 179, SpvOpFOrdEqual = 180, SpvOpFUnordNotEqual = 183, SpvOpFOrdLessThan = 184,
    SpvOpFOrdGreaterThan = 186, SpvOpFOrdLessThanEqual = 188, SpvOpFOrdGreaterThanEqual = 190,
    SpvOpAtomicIAdd = 234, SpvOpAtomicAnd = 240, SpvOpAtomicOr = 241, SpvOpAtomicXor = 242,
    SpvOpAtomicSMin = 236, SpvOpAtomicUMin = 237, SpvOpAtomicSMax = 238, SpvOpAtomicUMax = 239,
    SpvOpShiftRightLogical = 194, SpvOpShiftRightArithmetic = 195, SpvOpShiftLeftLogical = 196,
    SpvOpBitwiseOr = 197, SpvOpBitwiseXor = 198, SpvOpBitwiseAnd = 199, SpvOpNot = 200,
    SpvOpLoopMerge = 246, SpvOpSelectionMerge = 247, SpvOpLabel = 248, SpvOpBranch = 249,
    SpvOpBranchConditional = 250, SpvOpSwitch = 251, SpvOpReturn = 253, SpvOpReturnValue = 254, SpvOpUnreachable = 255,
    SpvOpTypeArray = 28, SpvOpConstantComposite = 44, SpvOpControlBarrier = 224,
};
enum
{
    SpvStorageInput = 1, SpvStoragePushConstant = 9, SpvStorageStorageBuffer = 12, SpvStorageFunction = 7,
    SpvStoragePrivate = 6,
    SpvDecBlock = 2, SpvDecNoContraction = 42, SpvDecArrayStride = 6, SpvDecNonWritable = 24, SpvDecBuiltIn = 11, SpvDecBinding = 33,
    SpvDecDescriptorSet = 34, SpvDecOffset = 35, SpvBuiltInGlobalInvocationId = 28,
    SpvStorageWorkgroup = 4, SpvBuiltInWorkgroupId = 26, SpvBuiltInLocalInvocationId = 27,
    SpvCapShader = 1, SpvCapFloat64 = 10, SpvCapInt64 = 11, SpvCapStorageBuffer8BitAccess = 4448,
    SpvCapDenormPreserve = 4464, SpvExecutionModeDenormPreserve = 4459,
    // GLSL.std.450
    GlslFAbs = 4, GlslSAbs = 5, GlslFloor = 8, GlslSin = 13, GlslCos = 14, GlslPow = 26, GlslExp = 27,
    GlslLog = 28, GlslSqrt = 31, GlslFMin = 37, GlslUMin = 38, GlslSMin = 39, GlslFMax = 40, GlslUMax = 41, GlslNMax = 80,
    GlslSMax = 42, GlslFma = 50,
};

static const uint32_t kExit = 0xffffffffu;

// ── the module being built ──────────────────────────────────────────────────

// One SPIR-V module: its sections in the order the format requires, ids, and
// caches so each type and constant is declared once. Everything is appended
// in the order the printer asks, so the port produces the same words.
@interface XTSpvModule : NSObject
@property(nonatomic) uint32_t bound;
@property(nonatomic) NSMutableArray<NSNumber*>* caps;
@property(nonatomic) NSMutableArray<NSNumber*>* head;       // ext imports, memory model, entry, modes
@property(nonatomic) NSMutableArray<NSNumber*>* decos;
@property(nonatomic) NSMutableArray<NSNumber*>* globals;    // types, constants, module variables
@property(nonatomic) NSMutableArray<NSNumber*>* funcs;
@property(nonatomic) NSMutableDictionary<NSString*, NSNumber*>* cache;
@property(nonatomic) BOOL usesInt64;
@property(nonatomic) BOOL usesFloat64;
@property(nonatomic) BOOL usesFloat32;
@property(nonatomic) BOOL uses8BitStorage;                  // a byte array is a buffer of 8-bit integers
@property(nonatomic) BOOL denorm;                           // an accuracy block: keep float subnormals (#2107)
@property(nonatomic) uint32_t glsl;                         // the GLSL.std.450 import, 0 until used
@end

@implementation XTSpvModule

- (instancetype)init
    {
    if ((self = [super init]))
        {
        _bound = 1;
        _caps = [NSMutableArray array];
        _head = [NSMutableArray array];
        _decos = [NSMutableArray array];
        _globals = [NSMutableArray array];
        _funcs = [NSMutableArray array];
        _cache = [NSMutableDictionary dictionary];
        }
    return self;
    }

- (uint32_t)newId
    {
    return _bound++;
    }

static void spvOp(NSMutableArray<NSNumber*>* sec, uint32_t op, NSArray<NSNumber*>* words)
    {
    [sec addObject:@(((uint32_t)(words.count + 1) << 16) | op)];
    [sec addObjectsFromArray:words];
    }

// A string operand: UTF-8, NUL-terminated, padded to a word.
static NSArray<NSNumber*>* spvString(NSString* s)
    {
    NSMutableData* d = [[s dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    NSUInteger pad = 4 - d.length % 4;
    [d increaseLengthBy:pad];
    NSMutableArray<NSNumber*>* w = [NSMutableArray array];
    const uint8_t* b = d.bytes;
    for (NSUInteger i = 0; i < d.length; i += 4)
        [w addObject:@((uint32_t)b[i] | (uint32_t)b[i + 1] << 8 | (uint32_t)b[i + 2] << 16 | (uint32_t)b[i + 3] << 24)];
    return w;
    }

// A cached global declaration: `key` names it; `make` appends it with the id given.
- (uint32_t)cached:(NSString*)key op:(uint32_t)op words:(NSArray<NSNumber*>*)words resultFirst:(BOOL)rf
    {
    NSNumber* have = self.cache[key];
    if (have)
        return have.unsignedIntValue;
    uint32_t i = [self newId];
    NSMutableArray<NSNumber*>* w = [NSMutableArray array];
    if (rf)
        [w addObject:@(i)];
    [w addObjectsFromArray:words];
    spvOp(self.globals, op, w);
    self.cache[key] = @(i);
    return i;
    }

- (uint32_t)typeVoid
    {
    return [self cached:@"void" op:SpvOpTypeVoid words:@[] resultFirst:YES];
    }

- (uint32_t)typeBool
    {
    return [self cached:@"bool" op:SpvOpTypeBool words:@[] resultFirst:YES];
    }

- (uint32_t)typeInt:(uint32_t)w
    {
    if (w == 64)
        self.usesInt64 = YES;
    return [self cached:[NSString stringWithFormat:@"i%u", w] op:SpvOpTypeInt words:@[ @(w), @0 ] resultFirst:YES];
    }

// The 8-bit integer a byte array's buffer holds. Only loads, stores and
// conversions use it, which StorageBuffer8BitAccess allows without Int8 (#7: a
// byte store was two atomics on its word).
- (uint32_t)typeInt8Storage
    {
    self.uses8BitStorage = YES;
    return [self cached:@"i8" op:SpvOpTypeInt words:@[ @8, @0 ] resultFirst:YES];
    }

// The signed type of the same width. The module holds one integer type a width
// and carries the signedness on the OPERATION (OpSDiv against OpUDiv), which
// every driver here honours — except OpSDiv and OpSRem, where the NVIDIA Vulkan
// driver reads the operand type's signedness as the operation's (bug 649: a
// negative divisor divided and remaindered unsigned). These two instructions
// carry this type instead, and the bits cross by OpBitcast.
- (uint32_t)typeIntSigned:(uint32_t)w
    {
    if (w == 64)
        self.usesInt64 = YES;
    return [self cached:[NSString stringWithFormat:@"s%u", w] op:SpvOpTypeInt words:@[ @(w), @1 ] resultFirst:YES];
    }

- (uint32_t)typeFloat:(uint32_t)w
    {
    if (w == 64)
        self.usesFloat64 = YES;
    if (w == 32)
        self.usesFloat32 = YES;
    return [self cached:[NSString stringWithFormat:@"f%u", w] op:SpvOpTypeFloat words:@[ @(w) ] resultFirst:YES];
    }

- (uint32_t)pointer:(uint32_t)sc to:(uint32_t)t
    {
    return [self cached:[NSString stringWithFormat:@"p%u_%u", sc, t] op:SpvOpTypePointer
                  words:@[ @(sc), @(t) ] resultFirst:YES];
    }

- (uint32_t)constant:(uint32_t)type bits:(uint64_t)bits wide:(BOOL)wide
    {
    NSString* key = [NSString stringWithFormat:@"c%u_%llu", type, (unsigned long long)bits];
    NSArray* w = wide ? @[ @(type), @0, @((uint32_t)bits), @((uint32_t)(bits >> 32)) ]
                      : @[ @(type), @0, @((uint32_t)bits) ];
    NSNumber* have = self.cache[key];
    if (have)
        return have.unsignedIntValue;
    uint32_t i = [self newId];
    NSMutableArray* ww = [w mutableCopy];
    ww[1] = @(i);
    spvOp(self.globals, SpvOpConstant, ww);
    self.cache[key] = @(i);
    return i;
    }

- (uint32_t)constBool:(BOOL)v
    {
    uint32_t b = [self typeBool];
    NSString* key = v ? @"true" : @"false";
    NSNumber* have = self.cache[key];
    if (have)
        return have.unsignedIntValue;
    uint32_t i = [self newId];
    spvOp(self.globals, v ? SpvOpConstantTrue : SpvOpConstantFalse, @[ @(b), @(i) ]);
    self.cache[key] = @(i);
    return i;
    }

- (uint32_t)u32:(uint32_t)v
    {
    return [self constant:[self typeInt:32] bits:v wide:NO];
    }

- (uint32_t)glslImport
    {
    if (!self.glsl)
        {
        self.glsl = [self newId];
        NSMutableArray* w = [NSMutableArray arrayWithObject:@(self.glsl)];
        [w addObjectsFromArray:spvString(@"GLSL.std.450")];
        // Imports go first in the head section.
        NSMutableArray* sec = [NSMutableArray array];
        spvOp(sec, SpvOpExtInstImport, w);
        [self.head replaceObjectsInRange:NSMakeRange(0, 0) withObjectsFromArray:sec];
        }
    return self.glsl;
    }

- (NSData*)words
    {
    NSMutableArray<NSNumber*>* all = [NSMutableArray array];
    [all addObjectsFromArray:@[ @0x07230203u, @0x00010600u, @0u, @(self.bound), @0u ]];
    NSMutableArray* caps = [NSMutableArray array];
    spvOp(caps, SpvOpCapability, @[ @(SpvCapShader) ]);
    if (self.usesInt64)
        spvOp(caps, SpvOpCapability, @[ @(SpvCapInt64) ]);
    if (self.usesFloat64)
        spvOp(caps, SpvOpCapability, @[ @(SpvCapFloat64) ]);
    if (self.uses8BitStorage)
        spvOp(caps, SpvOpCapability, @[ @(SpvCapStorageBuffer8BitAccess) ]);
    if (self.denorm)
        spvOp(caps, SpvOpCapability, @[ @(SpvCapDenormPreserve) ]);
    [all addObjectsFromArray:caps];
    [all addObjectsFromArray:self.head];
    [all addObjectsFromArray:self.decos];
    [all addObjectsFromArray:self.globals];
    [all addObjectsFromArray:self.funcs];
    NSMutableData* d = [NSMutableData dataWithLength:all.count * 4];
    uint8_t* p = d.mutableBytes;
    for (NSUInteger i = 0; i < all.count; i++)
        {
        uint32_t v = all[i].unsignedIntValue;
        p[4 * i] = (uint8_t)v;
        p[4 * i + 1] = (uint8_t)(v >> 8);
        p[4 * i + 2] = (uint8_t)(v >> 16);
        p[4 * i + 3] = (uint8_t)(v >> 24);
        }
    return d;
    }

@end

// ── the printer ─────────────────────────────────────────────────────────────

// Where a pointer value points, as an access chain: a base variable and the
// indexes into it (constant member numbers, then at most one dynamic index,
// held in a variable).
@interface XTSpvRecipe : NSObject
@property(nonatomic) uint32_t base;          // the variable
@property(nonatomic) uint32_t storage;       // its storage class
@property(nonatomic) NSArray<NSNumber*>* members;  // constant ids
@property(nonatomic) uint32_t indexVar;      // a Function variable holding the element index, or 0
@property(nonatomic) uint32_t indexType;     // that index's type id
@property(nonatomic) XTIRType* pointee;
@property(nonatomic) BOOL readOnly;
@property(nonatomic) BOOL words;            // a narrow element of a buffer of 32-bit words
@property(nonatomic) BOOL bytes;            // an element of a buffer of 8-bit integers
@property(nonatomic) uint32_t wordShift;    // a narrow captured value: its bit offset in its word, + 1 (0: none)
@property(nonatomic) BOOL local;            // a work item's own array (a Function array variable)
@property(nonatomic) BOOL runArray;         // a buffer whose one member is a runtime array (#563)
@end

@implementation XTSpvRecipe
@end

// One function being printed (the kernel or a helper).
@interface XTSpvFunc : NSObject
@property(nonatomic) NSMutableArray<NSNumber*>* vars;     // its Function variables, first in the entry block
@property(nonatomic) NSMutableDictionary<NSNumber*, NSNumber*>* locals;  // local array k -> its variable
@property(nonatomic) NSMutableArray<NSNumber*>* code;
@property(nonatomic) NSMutableDictionary<NSNumber*, NSNumber*>* varOf;      // value -> variable
@property(nonatomic) NSMutableDictionary<NSNumber*, XTSpvRecipe*>* recipeOf;  // pointer value -> recipe
@property(nonatomic) uint32_t pcVar;
@property(nonatomic) uint32_t retVar;
@property(nonatomic) uint32_t loopContinue;
@property(nonatomic) NSMutableSet<NSNumber*>* used;        // values some instruction reads
// The structured walk (spvStructured…): a dry run only checks the shape; the
// current block is open (not yet ended by a branch); each loop header's
// continue target and merge; where the kernel's return goes.
@property(nonatomic) BOOL dry;
@property(nonatomic) BOOL open;
@property(nonatomic) NSMutableDictionary<NSNumber*, NSNumber*>* loopCont;
@property(nonatomic) NSMutableDictionary<NSNumber*, NSNumber*>* loopMerge;
@property(nonatomic) uint32_t exitLabel;
@end

@implementation XTSpvFunc
@end

static NSString* spvBareName(NSString* callee)
    {
    // A function of the program spelled like a maths name is not one.
    if (!XTIRParIsMathCallee(callee))
        return @"";
    NSString* m = callee;
    if ([m hasPrefix:@"Math$"])
        m = [m substringFromIndex:5];
    NSRange r = [m rangeOfString:@"__"];
    if (r.location != NSNotFound)
        m = [m substringToIndex:r.location];
    if ([m hasPrefix:@"_xm_"])
        m = [m substringFromIndex:4];
    if ([m hasSuffix:@"f"] && m.length > 3)
        m = [m substringToIndex:m.length - 1];
    return m;
    }

static NSString* spvShownName(NSString* irName)
    {
    NSRange r = [irName rangeOfString:@"__"];
    NSString* s = (r.location != NSNotFound && r.location > 0) ? [irName substringToIndex:r.location] : irName;
    return [s stringByReplacingOccurrencesOfString:@"$" withString:@"."];
    }

static BOOL spvSigned(XTIRType* t)
    {
    return t.kind == XTIRTypeKindI8 || t.kind == XTIRTypeKindI16 || t.kind == XTIRTypeKindI32 ||
           t.kind == XTIRTypeKindI64;
    }

static BOOL spvIsFloat(XTIRType* t)
    {
    return t.kind == XTIRTypeKindF32 || t.kind == XTIRTypeKindF64;
    }

// The width of an 8- or 16-bit type (held in 32 bits); 0 for any other.
// The bytes of a value that memory holds narrower than a 32-bit word: an 8-
// or 16-bit integer, or a bool (one byte). 0 for any other type.
static uint32_t spvNarrowBytes(XTIRType* t)
    {
    switch (t.kind)
        {
        case XTIRTypeKindI8: case XTIRTypeKindU8: case XTIRTypeKindBool: return 1;
        case XTIRTypeKindI16: case XTIRTypeKindU16: return 2;
        default: return 0;
        }
    }

static uint32_t spvNarrowBits(XTIRType* t)
    {
    switch (t.kind)
        {
        case XTIRTypeKindI8: case XTIRTypeKindU8: return 8;
        case XTIRTypeKindI16: case XTIRTypeKindU16: return 16;
        default: return 0;
        }
    }

static BOOL spvNarrowSigned(XTIRType* t)
    {
    return t.kind == XTIRTypeKindI8 || t.kind == XTIRTypeKindI16;
    }

@interface XTIRParMSL (SPIRVState)
@property(nonatomic) XTSpvModule* spv;
@property(nonatomic) XTSpvFunc* sf;
@property(nonatomic) NSMutableDictionary<NSString*, NSNumber*>* spvHelpers;   // callee -> function id
@property(nonatomic) NSMutableDictionary<NSNumber*, NSNumber*>* memberOf;     // object field -> member index
@property(nonatomic) NSMutableDictionary<NSNumber*, NSNumber*>* narrowShiftOf; // narrow field -> bit offset in its word
@property(nonatomic) NSMutableSet<NSNumber*>* wordBufs;                         // buffer variables of 32-bit words
@property(nonatomic) NSMutableSet<NSNumber*>* byteBufs;                         // buffer variables of 8-bit integers
@property(nonatomic) uint32_t localObj;            // the kernel's Function copy of the object
@property(nonatomic) uint32_t dzVar;               // the divide-by-zero flag word (the last binding), or 0
@property(nonatomic) uint32_t dzHit;               // …the thread's "has divided by zero" (a Function bool) (#1926)
@property(nonatomic) uint32_t dzTid;               // …and its index, which it lowers its site's word to
@property(nonatomic) uint32_t localObjType;
@property(nonatomic) NSMutableDictionary<NSNumber*, NSNumber*>* bufVar;       // field / global index -> variable
@property(nonatomic) NSMutableDictionary<NSString*, NSNumber*>* spvTableVar;   // table name -> its array variable
@property(nonatomic) NSMutableDictionary<NSString*, NSNumber*>* spvTableComp;  // workgroup table name -> its constant composite
@property(nonatomic) NSMutableDictionary<NSString*, NSNumber*>* spvTblWg;      // workgroup table bytes: "used", "budget"
@property(nonatomic) BOOL span32;                                             // the 32-bit span form (no Int64)
@property(nonatomic) NSMutableSet<NSNumber*>* narrowVals;                     // in it, lo/hi loads held as u32
@property(nonatomic) NSDictionary<NSNumber*, NSString*>* fullCmps;            // the full form's compares: "h" / "l"
@property(nonatomic) uint32_t fullC;                                          // its SpecId 0 constant, or 0
@end

#import <objc/runtime.h>

@implementation XTIRParMSL (SPIRVState)

static char kSpv, kSf, kHelpers, kMember, kLocal, kLocalT, kDzVar, kDzHit, kDzTid, kBufVar, kNarrowShift, kWordBufs, kByteBufs, kSpan32, kNarrowVals, kFullCmps, kFullC, kTableVar, kTableComp, kTblWg;

- (NSDictionary*)fullCmps { return objc_getAssociatedObject(self, &kFullCmps); }
- (void)setFullCmps:(NSDictionary*)v { objc_setAssociatedObject(self, &kFullCmps, v, OBJC_ASSOCIATION_RETAIN); }
- (uint32_t)fullC { return [objc_getAssociatedObject(self, &kFullC) unsignedIntValue]; }
- (void)setFullC:(uint32_t)v { objc_setAssociatedObject(self, &kFullC, @(v), OBJC_ASSOCIATION_RETAIN); }

- (BOOL)span32 { return [objc_getAssociatedObject(self, &kSpan32) boolValue]; }
- (void)setSpan32:(BOOL)v { objc_setAssociatedObject(self, &kSpan32, @(v), OBJC_ASSOCIATION_RETAIN); }
- (NSMutableSet*)narrowVals { return objc_getAssociatedObject(self, &kNarrowVals); }
- (void)setNarrowVals:(NSMutableSet*)v { objc_setAssociatedObject(self, &kNarrowVals, v, OBJC_ASSOCIATION_RETAIN); }

- (NSMutableDictionary*)narrowShiftOf { return objc_getAssociatedObject(self, &kNarrowShift); }
- (void)setNarrowShiftOf:(NSMutableDictionary*)v { objc_setAssociatedObject(self, &kNarrowShift, v, OBJC_ASSOCIATION_RETAIN); }
- (NSMutableSet*)wordBufs { return objc_getAssociatedObject(self, &kWordBufs); }
- (void)setWordBufs:(NSMutableSet*)v { objc_setAssociatedObject(self, &kWordBufs, v, OBJC_ASSOCIATION_RETAIN); }
- (NSMutableSet*)byteBufs { return objc_getAssociatedObject(self, &kByteBufs); }
- (void)setByteBufs:(NSMutableSet*)v { objc_setAssociatedObject(self, &kByteBufs, v, OBJC_ASSOCIATION_RETAIN); }

- (XTSpvModule*)spv { return objc_getAssociatedObject(self, &kSpv); }
- (void)setSpv:(XTSpvModule*)v { objc_setAssociatedObject(self, &kSpv, v, OBJC_ASSOCIATION_RETAIN); }
- (XTSpvFunc*)sf { return objc_getAssociatedObject(self, &kSf); }
- (void)setSf:(XTSpvFunc*)v { objc_setAssociatedObject(self, &kSf, v, OBJC_ASSOCIATION_RETAIN); }
- (NSMutableDictionary*)spvHelpers { return objc_getAssociatedObject(self, &kHelpers); }
- (void)setSpvHelpers:(NSMutableDictionary*)v { objc_setAssociatedObject(self, &kHelpers, v, OBJC_ASSOCIATION_RETAIN); }
- (NSMutableDictionary*)memberOf { return objc_getAssociatedObject(self, &kMember); }
- (void)setMemberOf:(NSMutableDictionary*)v { objc_setAssociatedObject(self, &kMember, v, OBJC_ASSOCIATION_RETAIN); }
- (uint32_t)localObj { return [objc_getAssociatedObject(self, &kLocal) unsignedIntValue]; }
- (void)setLocalObj:(uint32_t)v { objc_setAssociatedObject(self, &kLocal, @(v), OBJC_ASSOCIATION_RETAIN); }
- (uint32_t)dzVar { return [objc_getAssociatedObject(self, &kDzVar) unsignedIntValue]; }
- (void)setDzVar:(uint32_t)v { objc_setAssociatedObject(self, &kDzVar, @(v), OBJC_ASSOCIATION_RETAIN); }
- (uint32_t)dzHit { return [objc_getAssociatedObject(self, &kDzHit) unsignedIntValue]; }
- (void)setDzHit:(uint32_t)v { objc_setAssociatedObject(self, &kDzHit, @(v), OBJC_ASSOCIATION_RETAIN); }
- (uint32_t)dzTid { return [objc_getAssociatedObject(self, &kDzTid) unsignedIntValue]; }
- (void)setDzTid:(uint32_t)v { objc_setAssociatedObject(self, &kDzTid, @(v), OBJC_ASSOCIATION_RETAIN); }
- (uint32_t)localObjType { return [objc_getAssociatedObject(self, &kLocalT) unsignedIntValue]; }
- (void)setLocalObjType:(uint32_t)v { objc_setAssociatedObject(self, &kLocalT, @(v), OBJC_ASSOCIATION_RETAIN); }
- (NSMutableDictionary*)bufVar { return objc_getAssociatedObject(self, &kBufVar); }
- (void)setBufVar:(NSMutableDictionary*)v { objc_setAssociatedObject(self, &kBufVar, v, OBJC_ASSOCIATION_RETAIN); }
- (NSMutableDictionary*)spvTableVar { return objc_getAssociatedObject(self, &kTableVar); }
- (void)setSpvTableVar:(NSMutableDictionary*)v { objc_setAssociatedObject(self, &kTableVar, v, OBJC_ASSOCIATION_RETAIN); }
- (NSMutableDictionary*)spvTableComp { return objc_getAssociatedObject(self, &kTableComp); }
- (void)setSpvTableComp:(NSMutableDictionary*)v { objc_setAssociatedObject(self, &kTableComp, v, OBJC_ASSOCIATION_RETAIN); }
- (NSMutableDictionary*)spvTblWg { return objc_getAssociatedObject(self, &kTblWg); }
- (void)setSpvTblWg:(NSMutableDictionary*)v { objc_setAssociatedObject(self, &kTblWg, v, OBJC_ASSOCIATION_RETAIN); }

@end

@implementation XTIRParMSL (SPIRV)

// ── types and values ────────────────────────────────────────────────────────

// A scalar type's id; 0 for a type this cut does not print.
- (uint32_t)spvType:(XTIRType*)t
    {
    switch (t.kind)
        {
        // 8- and 16-bit values live in 32 bits, sign- or zero-extended by
        // their own signedness, wrapped after every operation (spvCanon).
        case XTIRTypeKindI8: case XTIRTypeKindU8: case XTIRTypeKindI16: case XTIRTypeKindU16:
        case XTIRTypeKindI32: case XTIRTypeKindU32: return [self.spv typeInt:32];
        case XTIRTypeKindI64: case XTIRTypeKindU64: return [self.spv typeInt:64];
        case XTIRTypeKindF32: return [self.spv typeFloat:32];
        case XTIRTypeKindF64: return [self.spv typeFloat:64];
        case XTIRTypeKindBool: return [self.spv typeBool];
        default: return 0;
        }
    }

- (void)emit:(uint32_t)op words:(NSArray<NSNumber*>*)w
    {
    spvOp(self.sf.code, op, w);
    }

// A result-producing instruction into the current function: its new id.
- (uint32_t)emit:(uint32_t)op type:(uint32_t)t args:(NSArray<NSNumber*>*)a
    {
    uint32_t r = [self.spv newId];
    NSMutableArray* w = [NSMutableArray arrayWithObjects:@(t), @(r), nil];
    [w addObjectsFromArray:a];
    spvOp(self.sf.code, op, w);
    return r;
    }

// A Function variable of type t (declared at the head of the entry block).
- (uint32_t)localVar:(uint32_t)t
    {
    uint32_t p = [self.spv pointer:SpvStorageFunction to:t];
    uint32_t v = [self.spv newId];
    spvOp(self.sf.vars, SpvOpVariable, @[ @(p), @(v), @(SpvStorageFunction) ]);
    return v;
    }

- (uint32_t)label
    {
    return [self.spv newId];
    }

- (void)place:(uint32_t)label
    {
    [self emit:SpvOpLabel words:@[ @(label) ]];
    }

// A 32-bit value wrapped to narrow type t, in t's form: masked for an
// unsigned type, sign-extended from its top bit for a signed one. Any other
// type: v unchanged.
- (uint32_t)spvCanon:(uint32_t)v type:(XTIRType*)t
    {
    uint32_t bits = spvNarrowBits(t);
    if (!bits)
        return v;
    uint32_t i32 = [self.spv typeInt:32];
    if (!spvNarrowSigned(t))
        return [self emit:SpvOpBitwiseAnd type:i32 args:@[ @(v), @([self.spv u32:(1u << bits) - 1]) ]];
    uint32_t sh = [self.spv u32:32 - bits];
    uint32_t up = [self emit:SpvOpShiftLeftLogical type:i32 args:@[ @(v), @(sh) ]];
    return [self emit:SpvOpShiftRightArithmetic type:i32 args:@[ @(up), @(sh) ]];
    }

// a combined with b under a reduction's operator, as t. The kernel's workgroup
// tree and the module's fold entry point (bug 645) both need it, with the same
// instructions in the same order.
// The fixed order's fold (#2118), for one reduction: while more than one
// partial is left, each 256 of them (a missing one the identity) combined by
// the workgroup tree into slot b of the same buffer, level after level, until
// slot 0 holds the result. Slot b is written after the 256 that hold it were
// read, and read only at the next level; the barriers order the buffer's
// writes for the workgroup as well as its shared memory. As the port.
- (void)spvTreeFold:(NSString*)op isF:(BOOL)isF sgn:(BOOL)sgn type:(uint32_t)t sh:(uint32_t)sv red:(uint32_t)redV
           identity:(uint32_t)idv lid:(uint32_t)flid nparts:(uint32_t)nparts
    {
    XTSpvModule* m = self.spv;
    uint32_t u32t = [m typeInt:32];
    uint32_t bT = [m typeBool];
    uint32_t pW = [m pointer:SpvStorageWorkgroup to:t];
    uint32_t pRv = [m pointer:SpvStorageStorageBuffer to:t];
    uint32_t scope = [m u32:2];      // Workgroup
    uint32_t semAll = [m u32:0x148]; // AcquireRelease | UniformMemory | WorkgroupMemory
    uint32_t semW = [m u32:0x108];   // AcquireRelease | WorkgroupMemory
    uint32_t c1 = [m u32:1], c255 = [m u32:255], c256 = [m u32:256], zero = [m u32:0];
    uint32_t nv = [self localVar:u32t];
    uint32_t mv = [self localVar:u32t];
    uint32_t bv = [self localVar:u32t];
    [self emit:SpvOpStore words:@[ @(nv), @(nparts) ]];
    // while (n > 1)
    uint32_t h1 = [self label], k1 = [self label], b1 = [self label], c1l = [self label], e1 = [self label];
    [self emit:SpvOpBranch words:@[ @(h1) ]];
    [self place:h1];
    [self emit:SpvOpLoopMerge words:@[ @(e1), @(c1l), @0 ]];
    [self emit:SpvOpBranch words:@[ @(k1) ]];
    [self place:k1];
    uint32_t n0 = [self emit:SpvOpLoad type:u32t args:@[ @(nv) ]];
    [self emit:SpvOpBranchConditional words:@[ @([self emit:SpvOpUGreaterThan type:bT args:@[ @(n0), @(c1) ]]), @(b1), @(e1) ]];
    [self place:b1];
    uint32_t mval = [self emit:SpvOpUDiv type:u32t args:@[ @([self emit:SpvOpIAdd type:u32t args:@[ @(n0), @(c255) ]]), @(c256) ]];
    [self emit:SpvOpStore words:@[ @(mv), @(mval) ]];
    [self emit:SpvOpStore words:@[ @(bv), @(zero) ]];
    // for (b = 0; b < m; b++)
    uint32_t h2 = [self label], k2 = [self label], b2 = [self label], c2 = [self label], e2 = [self label];
    [self emit:SpvOpBranch words:@[ @(h2) ]];
    [self place:h2];
    [self emit:SpvOpLoopMerge words:@[ @(e2), @(c2), @0 ]];
    [self emit:SpvOpBranch words:@[ @(k2) ]];
    [self place:k2];
    uint32_t bcur = [self emit:SpvOpLoad type:u32t args:@[ @(bv) ]];
    uint32_t mcur = [self emit:SpvOpLoad type:u32t args:@[ @(mv) ]];
    [self emit:SpvOpBranchConditional words:@[ @([self emit:SpvOpULessThan type:bT args:@[ @(bcur), @(mcur) ]]), @(b2), @(e2) ]];
    [self place:b2];
    uint32_t nn = [self emit:SpvOpLoad type:u32t args:@[ @(nv) ]];
    uint32_t j = [self emit:SpvOpIAdd type:u32t args:@[ @([self emit:SpvOpIMul type:u32t args:@[ @(bcur), @(c256) ]]), @(flid) ]];
    uint32_t mine = [self emit:SpvOpAccessChain type:pW args:@[ @(sv), @(flid) ]];
    // sh[lid] = j < n ? red[j] : identity
    uint32_t inb = [self emit:SpvOpULessThan type:bT args:@[ @(j), @(nn) ]];
    uint32_t tIn = [self label], tOut = [self label], tM = [self label];
    [self emit:SpvOpSelectionMerge words:@[ @(tM), @0 ]];
    [self emit:SpvOpBranchConditional words:@[ @(inb), @(tIn), @(tOut) ]];
    [self place:tIn];
    uint32_t pj = [self emit:SpvOpAccessChain type:pRv args:@[ @(redV), @(zero), @(j) ]];
    [self emit:SpvOpStore words:@[ @(mine), @([self emit:SpvOpLoad type:t args:@[ @(pj) ]]) ]];
    [self emit:SpvOpBranch words:@[ @(tM) ]];
    [self place:tOut];
    [self emit:SpvOpStore words:@[ @(mine), @(idv) ]];
    [self emit:SpvOpBranch words:@[ @(tM) ]];
    [self place:tM];
    [self emit:SpvOpControlBarrier words:@[ @(scope), @(scope), @(semAll) ]];
    for (uint32_t sw = 128; sw >= 1; sw /= 2)
        {
        uint32_t swc = [m u32:sw];
        uint32_t c = [self emit:SpvOpULessThan type:bT args:@[ @(flid), @(swc) ]];
        uint32_t tb = [self label], tm = [self label];
        [self emit:SpvOpSelectionMerge words:@[ @(tm), @0 ]];
        [self emit:SpvOpBranchConditional words:@[ @(c), @(tb), @(tm) ]];
        [self place:tb];
        uint32_t pa = [self emit:SpvOpAccessChain type:pW args:@[ @(sv), @(flid) ]];
        uint32_t ta = [self emit:SpvOpLoad type:t args:@[ @(pa) ]];
        uint32_t pbo = [self emit:SpvOpAccessChain type:pW args:@[ @(sv), @([self emit:SpvOpIAdd type:u32t args:@[ @(flid), @(swc) ]]) ]];
        uint32_t tbo = [self emit:SpvOpLoad type:t args:@[ @(pbo) ]];
        [self emit:SpvOpStore words:@[ @(pa), @([self spvCombine:op isF:isF sgn:sgn type:t boolT:bT a:ta b:tbo]) ]];
        [self emit:SpvOpBranch words:@[ @(tm) ]];
        [self place:tm];
        [self emit:SpvOpControlBarrier words:@[ @(scope), @(scope), @(semW) ]];
        }
    // lid 0: red[b] = sh[0]
    uint32_t w0 = [self emit:SpvOpIEqual type:bT args:@[ @(flid), @(zero) ]];
    uint32_t wb = [self label], wm = [self label];
    [self emit:SpvOpSelectionMerge words:@[ @(wm), @0 ]];
    [self emit:SpvOpBranchConditional words:@[ @(w0), @(wb), @(wm) ]];
    [self place:wb];
    uint32_t s0 = [self emit:SpvOpAccessChain type:pW args:@[ @(sv), @(zero) ]];
    uint32_t pdst = [self emit:SpvOpAccessChain type:pRv args:@[ @(redV), @(zero), @(bcur) ]];
    [self emit:SpvOpStore words:@[ @(pdst), @([self emit:SpvOpLoad type:t args:@[ @(s0) ]]) ]];
    [self emit:SpvOpBranch words:@[ @(wm) ]];
    [self place:wm];
    [self emit:SpvOpControlBarrier words:@[ @(scope), @(scope), @(semAll) ]];
    [self emit:SpvOpBranch words:@[ @(c2) ]];
    [self place:c2];
    [self emit:SpvOpStore words:@[ @(bv), @([self emit:SpvOpIAdd type:u32t args:@[ @([self emit:SpvOpLoad type:u32t args:@[ @(bv) ]]), @(c1) ]]) ]];
    [self emit:SpvOpBranch words:@[ @(h2) ]];
    [self place:e2];
    [self emit:SpvOpBranch words:@[ @(c1l) ]];
    [self place:c1l];
    [self emit:SpvOpStore words:@[ @(nv), @([self emit:SpvOpLoad type:u32t args:@[ @(mv) ]]) ]];
    [self emit:SpvOpBranch words:@[ @(h1) ]];
    [self place:e1];
    }

- (uint32_t)spvCombine:(NSString*)op isF:(BOOL)isF sgn:(BOOL)sgn
                  type:(uint32_t)t boolT:(uint32_t)boolT a:(uint32_t)a b:(uint32_t)b
    {
    if ([op isEqualToString:@"+"])
        return [self emit:isF ? SpvOpFAdd : SpvOpIAdd type:t args:@[ @(a), @(b) ]];
    if ([op isEqualToString:@"*"])
        return [self emit:isF ? SpvOpFMul : SpvOpIMul type:t args:@[ @(a), @(b) ]];
    if ([op isEqualToString:@"&"])
        return [self emit:SpvOpBitwiseAnd type:t args:@[ @(a), @(b) ]];
    if ([op isEqualToString:@"|"])
        return [self emit:SpvOpBitwiseOr type:t args:@[ @(a), @(b) ]];
    if ([op isEqualToString:@"^"])
        return [self emit:SpvOpBitwiseXor type:t args:@[ @(a), @(b) ]];
    BOOL isMin = [op isEqualToString:@"min"];
    uint32_t cmpOp = isF ? (isMin ? SpvOpFOrdLessThan : SpvOpFOrdGreaterThan)
                   : sgn ? (isMin ? SpvOpSLessThan : SpvOpSGreaterThan)
                         : (isMin ? SpvOpULessThan : SpvOpUGreaterThan);
    uint32_t cmp = [self emit:cmpOp type:boolT args:@[ @(a), @(b) ]];
    return [self emit:SpvOpSelect type:t args:@[ @(cmp), @(a), @(b) ]];
    }

// An operand's value (an id), as type `want` for an immediate; 0 when it cannot be.
// The type a value takes in the kernel: a load of lo or hi that is only
// truncated to 32 bits or less is a u32 in the 32-bit span form.
- (XTIRType*)spvValType:(uint32_t)valueId type:(XTIRType*)t
    {
    if (self.span32 && [self.narrowVals containsObject:@(valueId)])
        return [XTIRType u32Type];
    return t;
    }

// A float to an integer, saturating (LANGUAGE-SPEC 3.1; OpConvertFTo* is
// undefined out of range): NaN 0 (tested by its bits), the low end by FMax,
// and the high end by FMin where the type's maximum is a float (8 and 16
// bits); wider, by FMin to the largest float below the end (the end's bits
// less one) and a select of the maximum from the end up. No out-of-range value
// is ever converted. As the port.
- (uint32_t)spvFpToInt:(XTIRType*)st result:(XTIRType*)rt type:(uint32_t)ty value:(uint32_t)a signed:(BOOL)sgn
    {
    BOOL d = st.kind == XTIRTypeKindF64;
    uint32_t ft = [self.spv typeFloat:d ? 64 : 32];
    uint32_t it = [self.spv typeInt:d ? 64 : 32];
    uint32_t bt = [self.spv typeBool];
    NSUInteger w = rt.byteWidth;
    uint32_t t = 0;
    if (!sgn)
        {
        // Unsigned: NMax gives the operand that is not NaN, so NaN and every
        // negative value become 0 in one instruction. As the port.
        uint32_t kz = [self.spv constant:ft bits:0 wide:d];
        t = [self emit:SpvOpExtInst type:ft args:@[ @([self.spv glslImport]), @(GlslNMax), @(a), @(kz) ]];
        }
    else
        {
        uint32_t bits = [self emit:SpvOpBitcast type:it args:@[ @(a) ]];
        uint32_t mag = [self emit:SpvOpBitwiseAnd type:it
                             args:@[ @(bits), @([self.spv constant:it bits:d ? 0x7FFFFFFFFFFFFFFFull : 0x7FFFFFFFull wide:d]) ]];
        uint32_t nan = [self emit:SpvOpUGreaterThan type:bt
                             args:@[ @(mag), @([self.spv constant:it bits:d ? 0x7FF0000000000000ull : 0x7F800000ull wide:d]) ]];
        t = [self emit:SpvOpSelect type:ft args:@[ @(nan), @([self.spv constant:ft bits:0 wide:d]), @(a) ]];
        uint64_t lo = w == 1 ? (d ? 0xC060000000000000ull : 0xC3000000ull)
                    : w == 2 ? (d ? 0xC0E0000000000000ull : 0xC7000000ull)
                    : w == 4 ? (d ? 0xC1E0000000000000ull : 0xCF000000ull)
                    : (d ? 0xC3E0000000000000ull : 0xDF000000ull);
        uint32_t klo = [self.spv constant:ft bits:lo wide:d];
        t = [self emit:SpvOpExtInst type:ft args:@[ @([self.spv glslImport]), @(GlslFMax), @(t), @(klo) ]];
        }
    if (w <= 2)
        {
        uint64_t hi = sgn ? (w == 1 ? (d ? 0x405FC00000000000ull : 0x42FE0000ull) : (d ? 0x40DFFFC000000000ull : 0x46FFFE00ull))
                          : (w == 1 ? (d ? 0x406FE00000000000ull : 0x437F0000ull) : (d ? 0x40EFFFE000000000ull : 0x477FFF00ull));
        uint32_t khi = [self.spv constant:ft bits:hi wide:d];
        t = [self emit:SpvOpExtInst type:ft args:@[ @([self.spv glslImport]), @(GlslFMin), @(t), @(khi) ]];
        return [self spvCanon:[self emit:sgn ? SpvOpConvertFToS : SpvOpConvertFToU type:ty args:@[ @(t) ]] type:rt];
        }
    uint64_t he = sgn ? (w == 4 ? (d ? 0x41E0000000000000ull : 0x4F000000ull) : (d ? 0x43E0000000000000ull : 0x5F000000ull))
                      : (w == 4 ? (d ? 0x41F0000000000000ull : 0x4F800000ull) : (d ? 0x43F0000000000000ull : 0x5F800000ull));
    uint32_t khm = [self.spv constant:ft bits:he - 1 wide:d];
    t = [self emit:SpvOpExtInst type:ft args:@[ @([self.spv glslImport]), @(GlslFMin), @(t), @(khm) ]];
    uint32_t c = [self emit:sgn ? SpvOpConvertFToS : SpvOpConvertFToU type:ty args:@[ @(t) ]];
    uint32_t big = [self emit:SpvOpFOrdGreaterThanEqual type:bt args:@[ @(a), @([self.spv constant:ft bits:he wide:d]) ]];
    int64_t mx = sgn ? (w == 4 ? 2147483647LL : INT64_MAX) : (w == 4 ? 4294967295LL : -1LL);
    uint32_t m = [self value:[XTIROperand immIWithType:rt value:mx] type:rt];
    return [self emit:SpvOpSelect type:ty args:@[ @(big), @(m), @(c) ]];
    }

- (uint32_t)value:(XTIROperand*)op type:(nullable XTIRType*)want
    {
    switch (op.kind)
        {
        case XTIROperandKindUse:
            {
            NSNumber* var = self.sf.varOf[@(op.valueId)];
            XTIRType* t = [self spvValType:op.valueId type:[self typeOf:op.valueId]];
            if (!var)
                {
                // A helper's parameter that was never stored: not reached here,
                // every parameter has a variable.
                return 0;
                }
            return [self emit:SpvOpLoad type:[self spvType:t] args:@[ var ]];
            }
        case XTIROperandKindImmI:
            {
            if (!want)
                return 0;
            if (want.kind == XTIRTypeKindBool)
                return [self.spv constBool:op.intValue != 0];
            uint32_t t = [self spvType:want];
            if (!t || spvIsFloat(want))
                return 0;
            BOOL wide = want.kind == XTIRTypeKindI64 || want.kind == XTIRTypeKindU64;
            int64_t iv = op.intValue;
            uint32_t nb = spvNarrowBits(want);
            if (nb)
                {
                // In the type's 32-bit form.
                uint64_t mask = (1ull << nb) - 1;
                iv = (int64_t)((uint64_t)iv & mask);
                if (spvNarrowSigned(want) && (iv >> (nb - 1)) & 1)
                    iv = iv - (int64_t)(1ull << nb);
                }
            return [self.spv constant:t bits:wide ? (uint64_t)iv : (uint64_t)(uint32_t)iv wide:wide];
            }
        case XTIROperandKindImmF:
            {
            uint64_t raw = op.floatRawBytes;
            if (want.kind == XTIRTypeKindF64)
                return [self.spv constant:[self.spv typeFloat:64] bits:raw wide:YES];
            if (want.kind != XTIRTypeKindF32)
                return 0;
            double d;
            memcpy(&d, &raw, sizeof d);
            float f = (float)d;
            uint32_t bits;
            memcpy(&bits, &f, sizeof bits);
            return [self.spv constant:[self.spv typeFloat:32] bits:bits wide:NO];
            }
        default:
            return 0;
        }
    }

// v, the value of o, as 1 or 0 of type t where o is a bool; else v. As the port.
- (uint32_t)boolInt:(XTIROperand*)o value:(uint32_t)v type:(XTIRType*)t
    {
    if (o.kind != XTIROperandKindUse || [self spvValType:o.valueId type:[self typeOf:o.valueId]].kind != XTIRTypeKindBool)
        return v;
    uint32_t one = [self value:[XTIROperand immIWithType:t value:1] type:t];
    uint32_t zero = [self value:[XTIROperand immIWithType:t value:0] type:t];
    if (!one || !zero)
        return 0;
    return [self emit:SpvOpSelect type:[self spvType:t] args:@[ @(v), @(one), @(zero) ]];
    }

// A result no one reads has no variable (#2063): a call kept for what it
// does, its value unused. There is nothing to store.
- (void)setResult:(XTIRInsn*)i to:(uint32_t)v
    {
    NSNumber* var = self.sf.varOf[@(i.result.valueId)];
    if (!var)
        return;
    [self emit:SpvOpStore words:@[ var, @(v) ]];
    }

// The id of a pointer to where `recipe` points (an OpAccessChain, or the base).
- (uint32_t)address:(XTSpvRecipe*)r
    {
    uint32_t et = [self spvType:r.pointee];
    if (!et)
        return 0;
    NSMutableArray* idx = [NSMutableArray arrayWithArray:r.members];
    if (r.indexVar)
        [idx addObject:@([self emit:SpvOpLoad type:r.indexType args:@[ @(r.indexVar) ]])];
    else if (r.local || r.runArray)
        [idx addObject:@([self.spv u32:0])];   // the array itself, a work item's or a buffer's: its first element (#563)
    if (!idx.count)
        return r.base;
    NSMutableArray* a = [NSMutableArray arrayWithObject:@(r.base)];
    [a addObjectsFromArray:idx];
    return [self emit:SpvOpAccessChain type:[self.spv pointer:r.storage to:et] args:a];
    }

// A narrow element of a word buffer: a pointer to its 32-bit word, and in
// *shift the bit offset of its bits in that word (a u32 id).
- (uint32_t)wordAddress:(XTSpvRecipe*)r shift:(uint32_t*)shift
    {
    uint32_t u32t = [self.spv typeInt:32];
    uint32_t n = spvNarrowBytes(r.pointee);
    if (!n || !r.indexVar)
        return 0;
    uint32_t idx = [self emit:SpvOpLoad type:r.indexType args:@[ @(r.indexVar) ]];
    if (r.indexType != u32t)
        idx = [self emit:SpvOpUConvert type:u32t args:@[ @(idx) ]];
    uint32_t word = [self emit:SpvOpShiftRightLogical type:u32t args:@[ @(idx), @([self.spv u32:n == 1 ? 2 : 1]) ]];
    uint32_t low = [self emit:SpvOpBitwiseAnd type:u32t args:@[ @(idx), @([self.spv u32:n == 1 ? 3 : 1]) ]];
    *shift = [self emit:SpvOpShiftLeftLogical type:u32t args:@[ @(low), @([self.spv u32:n == 1 ? 3 : 4]) ]];
    NSMutableArray* a = [NSMutableArray arrayWithObject:@(r.base)];
    [a addObjectsFromArray:r.members];
    [a addObject:@(word)];
    return [self emit:SpvOpAccessChain type:[self.spv pointer:r.storage to:u32t] args:a];
    }

// A narrow value from its word: shifted down, then masked (unsigned),
// sign-extended (signed) or compared with 0 (bool), in the value's own form.
- (uint32_t)narrowFrom:(uint32_t)word shift:(uint32_t)shift type:(XTIRType*)t
    {
    uint32_t u32t = [self.spv typeInt:32];
    uint32_t v = [self emit:SpvOpShiftRightLogical type:u32t args:@[ @(word), @(shift) ]];
    if (t.kind == XTIRTypeKindBool)
        {
        uint32_t b = [self emit:SpvOpBitwiseAnd type:u32t args:@[ @(v), @([self.spv u32:0xFF]) ]];
        return [self emit:SpvOpINotEqual type:[self.spv typeBool] args:@[ @(b), @([self.spv u32:0]) ]];
        }
    if (spvNarrowSigned(t))
        return [self spvCanon:v type:t];
    return [self emit:SpvOpBitwiseAnd type:u32t args:@[ @(v), @([self.spv u32:(1u << spvNarrowBits(t)) - 1]) ]];
    }

// A narrow field of the kernel's own copy of the object — a reduction — in
// the 32-bit word it shares with its neighbours: the word with the field's
// bits cleared, then set. The copy is the thread's alone, so no atomics.
- (BOOL)fieldStore:(XTSpvRecipe*)r value:(uint32_t)v
    {
    uint32_t u32t = [self.spv typeInt:32];
    NSMutableArray* a = [NSMutableArray arrayWithObject:@(r.base)];
    [a addObjectsFromArray:r.members];
    uint32_t p = [self emit:SpvOpAccessChain type:[self.spv pointer:r.storage to:u32t] args:a];
    uint32_t word = [self emit:SpvOpLoad type:u32t args:@[ @(p) ]];
    uint32_t sh = r.wordShift - 1;
    uint32_t low = (1u << (8 * spvNarrowBytes(r.pointee))) - 1;   // a bool is a byte
    if (r.pointee.kind == XTIRTypeKindBool)
        v = [self emit:SpvOpSelect type:u32t args:@[ @(v), @([self.spv u32:1]), @([self.spv u32:0]) ]];
    uint32_t bits = [self emit:SpvOpShiftLeftLogical type:u32t
                          args:@[ @([self emit:SpvOpBitwiseAnd type:u32t args:@[ @(v), @([self.spv u32:low]) ]]),
                                  @([self.spv u32:sh]) ]];
    uint32_t kept = [self emit:SpvOpBitwiseAnd type:u32t args:@[ @(word), @([self.spv u32:~(low << sh)]) ]];
    [self emit:SpvOpStore words:@[ @(p), @([self emit:SpvOpBitwiseOr type:u32t args:@[ @(kept), @(bits) ]]) ]];
    return YES;
    }

- (uint32_t)narrowLoad:(XTSpvRecipe*)r
    {
    uint32_t u32t = [self.spv typeInt:32];
    if (r.wordShift)
        {
        // A captured value: its word of the object's copy.
        NSMutableArray* a = [NSMutableArray arrayWithObject:@(r.base)];
        [a addObjectsFromArray:r.members];
        uint32_t p = [self emit:SpvOpAccessChain type:[self.spv pointer:r.storage to:u32t] args:a];
        uint32_t word = [self emit:SpvOpLoad type:u32t args:@[ @(p) ]];
        return [self narrowFrom:word shift:[self.spv u32:r.wordShift - 1] type:r.pointee];
        }
    uint32_t shift = 0;
    uint32_t p = [self wordAddress:r shift:&shift];
    if (!p)
        return 0;
    uint32_t word = [self emit:SpvOpLoad type:u32t args:@[ @(p) ]];
    return [self narrowFrom:word shift:shift type:r.pointee];
    }

// Clear the element's bits in its word, then set them: two atomic updates, so
// that a neighbour writing the other bytes of the word at the same time keeps
// its bytes. Device scope, relaxed: they commute, and nothing is ordered by them.
- (BOOL)narrowStore:(XTSpvRecipe*)r value:(uint32_t)v
    {
    uint32_t u32t = [self.spv typeInt:32];
    uint32_t shift = 0;
    uint32_t p = [self wordAddress:r shift:&shift];
    if (!p)
        return NO;
    uint32_t mask = [self.spv u32:spvNarrowBytes(r.pointee) == 1 ? 0xFF : 0xFFFF];
    uint32_t bits = r.pointee.kind == XTIRTypeKindBool
                        ? [self emit:SpvOpSelect type:u32t args:@[ @(v), @([self.spv u32:1]), @([self.spv u32:0]) ]]
                        : [self emit:SpvOpBitwiseAnd type:u32t args:@[ @(v), @(mask) ]];
    uint32_t keep = [self emit:SpvOpNot type:u32t
                          args:@[ @([self emit:SpvOpShiftLeftLogical type:u32t args:@[ @(mask), @(shift) ]]) ]];
    uint32_t scope = [self.spv u32:1];   // Device
    uint32_t sem = [self.spv u32:0];     // relaxed
    [self emit:SpvOpAtomicAnd type:u32t args:@[ @(p), @(scope), @(sem), @(keep) ]];
    [self emit:SpvOpAtomicOr type:u32t
          args:@[ @(p), @(scope), @(sem), @([self emit:SpvOpShiftLeftLogical type:u32t args:@[ @(bits), @(shift) ]]) ]];
    return YES;
    }

// An element of a buffer of 8-bit integers (#7): its address, a plain load
// widened to the value's 32-bit form (sign-extended for I8, compared with 0 for
// Bool), and a plain store of the low byte. As the port.
- (uint32_t)byteAddress:(XTSpvRecipe*)r
    {
    if (!r.indexVar)
        return 0;
    NSMutableArray* a = [NSMutableArray arrayWithObject:@(r.base)];
    [a addObjectsFromArray:r.members];
    [a addObject:@([self emit:SpvOpLoad type:r.indexType args:@[ @(r.indexVar) ]])];
    uint32_t pt = [self.spv pointer:r.storage to:[self.spv typeInt8Storage]];
    return [self emit:SpvOpAccessChain type:pt args:a];
    }

- (uint32_t)byteLoad:(XTSpvRecipe*)r
    {
    uint32_t p = [self byteAddress:r];
    if (!p)
        return 0;
    uint32_t u32t = [self.spv typeInt:32];
    uint32_t b = [self emit:SpvOpLoad type:[self.spv typeInt8Storage] args:@[ @(p) ]];
    if (r.pointee.kind == XTIRTypeKindBool)
        {
        uint32_t wv = [self emit:SpvOpUConvert type:u32t args:@[ @(b) ]];
        uint32_t bt = [self.spv typeBool];
        return [self emit:SpvOpINotEqual type:bt args:@[ @(wv), @([self.spv u32:0]) ]];
        }
    uint32_t wv = [self emit:SpvOpUConvert type:u32t args:@[ @(b) ]];
    return spvNarrowSigned(r.pointee) ? [self spvCanon:wv type:r.pointee] : wv;
    }

// A bool value stored to an integer element (a `(u8)b` the lowering leaves
// as the bool itself): its 0 or 1 selected first, in the 32-bit form a narrow
// store takes or in the element's own type.
- (uint32_t)boolAsInt:(XTIROperand*)vo recipe:(XTSpvRecipe*)r value:(uint32_t)v
    {
    if (!v || vo.kind != XTIROperandKindUse)
        return v;
    XTIRType* vt = [self spvValType:vo.valueId type:[self typeOf:vo.valueId]];
    if (vt.kind != XTIRTypeKindBool || r.pointee.kind == XTIRTypeKindBool)
        return v;
    if (r.wordShift || r.bytes || r.words)
        {
        uint32_t u32t = [self.spv typeInt:32];
        uint32_t one = [self.spv u32:1];
        uint32_t zero = [self.spv u32:0];
        return [self emit:SpvOpSelect type:u32t args:@[ @(v), @(one), @(zero) ]];
        }
    uint32_t t = [self spvType:r.pointee];
    if (!t || spvIsFloat(r.pointee))
        return 0;
    BOOL wide = r.pointee.kind == XTIRTypeKindI64 || r.pointee.kind == XTIRTypeKindU64;
    uint32_t one = [self.spv constant:t bits:1 wide:wide];
    uint32_t zero = [self.spv constant:t bits:0 wide:wide];
    return [self emit:SpvOpSelect type:t args:@[ @(v), @(one), @(zero) ]];
    }

- (BOOL)byteStore:(XTSpvRecipe*)r value:(uint32_t)v
    {
    uint32_t p = [self byteAddress:r];
    if (!p)
        return NO;
    uint32_t u32t = [self.spv typeInt:32];
    uint32_t wv = v;
    if (r.pointee.kind == XTIRTypeKindBool)
        {
        uint32_t one = [self.spv u32:1];
        uint32_t zero = [self.spv u32:0];
        wv = [self emit:SpvOpSelect type:u32t args:@[ @(v), @(one), @(zero) ]];
        }
    uint32_t i8t = [self.spv typeInt8Storage];
    [self emit:SpvOpStore words:@[ @(p), @([self emit:SpvOpUConvert type:i8t args:@[ @(wv) ]]) ]];
    return YES;
    }

// ── instructions ────────────────────────────────────────────────────────────

- (BOOL)spvBinary:(XTIRInsn*)i
    {
    XTIRType* t = i.result.type;
    uint32_t ty = [self spvType:t];
    uint32_t a = [self value:i.operands[0] type:t];
    uint32_t b = [self value:i.operands[1] type:t];
    if (!ty || !a || !b)
        return NO;
    // A bool operand of integer arithmetic (a `(u8)` of a comparison is
    // dropped, a Bool being a byte): 1 or 0 first. As the port.
    if (t.kind != XTIRTypeKindBool)
        {
        a = [self boolInt:i.operands[0] value:a type:t];
        b = [self boolInt:i.operands[1] value:b type:t];
        if (!a || !b)
            return NO;
        }
    // A narrow operand is held in its own type's form; an operation of the
    // other signedness rereads its bits that way first.
    uint32_t nb = spvNarrowBits(t);
    if (nb)
        {
        BOOL wantsUnsigned = i.opcode == XTIROpUDiv || i.opcode == XTIROpURem || i.opcode == XTIROpLShr;
        BOOL wantsSigned = i.opcode == XTIROpSDiv || i.opcode == XTIROpSRem || i.opcode == XTIROpAShr;
        XTIRType* as = nil;
        if (wantsUnsigned && spvNarrowSigned(t))
            as = nb == 8 ? [XTIRType u8Type] : [XTIRType u16Type];
        else if (wantsSigned && !spvNarrowSigned(t))
            as = nb == 8 ? [XTIRType i8Type] : [XTIRType i16Type];
        if (as)
            {
            a = [self spvCanon:a type:as];
            if (i.opcode != XTIROpLShr && i.opcode != XTIROpAShr)
                b = [self spvCanon:b type:as];
            }
        }
    if (t.kind == XTIRTypeKindF32 && [XTIRParMSL keepSubnormals]
        && (i.opcode == XTIROpFAdd || i.opcode == XTIROpFSub || i.opcode == XTIROpFMul || i.opcode == XTIROpFDiv))
        {
        // A block that keeps subnormals (setKeepSubnormals:): ParSoftFloat.xc's.
        uint32_t fid = [self spvHelperId:i.opcode == XTIROpFAdd ? @"xcFaddRn" : i.opcode == XTIROpFSub ? @"xcFsubRn"
                                       : i.opcode == XTIROpFMul ? @"xcFmulRn" : @"xcFdivRn"];
        if (!fid)
            {
            [self because:@"it computes in bf16 or another pack whose values reach below float's normal range, and "
                          @"its GPU version has no float arithmetic that keeps them"];
            return NO;
            }
        [self setResult:i to:[self emit:SpvOpFunctionCall type:ty args:@[ @(fid), @(a), @(b) ]]];
        return YES;
        }
    uint32_t op;
    switch (i.opcode)
        {
        case XTIROpAdd: op = SpvOpIAdd; break;
        case XTIROpSub: op = SpvOpISub; break;
        case XTIROpMul: op = SpvOpIMul; break;
        case XTIROpUDiv: op = SpvOpUDiv; break;
        case XTIROpSDiv: op = SpvOpSDiv; break;
        case XTIROpURem: op = SpvOpUMod; break;
        case XTIROpSRem: op = SpvOpSRem; break;
        case XTIROpAnd: op = t.kind == XTIRTypeKindBool ? SpvOpLogicalAnd : SpvOpBitwiseAnd; break;
        case XTIROpOr: op = t.kind == XTIRTypeKindBool ? 166 /* OpLogicalOr */ : SpvOpBitwiseOr; break;
        case XTIROpXor: op = t.kind == XTIRTypeKindBool ? SpvOpLogicalNotEqual : SpvOpBitwiseXor; break;
        case XTIROpShl: op = SpvOpShiftLeftLogical; break;
        case XTIROpLShr: op = SpvOpShiftRightLogical; break;
        case XTIROpAShr: op = SpvOpShiftRightArithmetic; break;
        case XTIROpFAdd: op = SpvOpFAdd; break;
        case XTIROpFSub: op = SpvOpFSub; break;
        case XTIROpFMul: op = SpvOpFMul; break;
        case XTIROpFDiv:
            // Vulkan's division is within 2.5 ULP, not correctly rounded: an
            // accuracy block divides in integer arithmetic (ParSoftFloat.xc).
            if (!self.fast)
                {
                uint32_t fid = [self spvHelperId:@"xcFdivRn"];
                if (!fid)
                    {
                    [self because:@"it divides floats, which a Vulkan GPU does not round exactly, and the block's "
                                  @"goal is accuracy"];
                    return NO;
                    }
                [self setResult:i to:[self emit:SpvOpFunctionCall type:ty args:@[ @(fid), @(a), @(b) ]]];
                return YES;
                }
            op = SpvOpFDiv;
            break;
        default: return NO;
        }
    // A signed divide carries the SIGNED type on the instruction: the module
    // holds one integer type a width and carries the signedness on the
    // OPERATION (OpSDiv against OpUDiv), which the drivers honour here. The
    // bits are the same, so the operands and the result cross by OpBitcast and
    // cost nothing.
    //
    // The most negative value divided by -1 wraps: the quotient is the
    // dividend and the remainder 0. OpSDiv leaves it undefined, so the
    // division never sees -1: it divides by 1, and the quotient is then 0 - a.
    // The port does the same.
    BOOL w64 = t.kind == XTIRTypeKindI64;
    uint32_t m1 = 0, b1 = b;
    if (spvSigned(t) && (op == SpvOpSDiv || op == SpvOpSRem))
        {
        m1 = [self emit:SpvOpIEqual type:[self.spv typeBool]
                   args:@[ @(b), @([self.spv constant:ty bits:(w64 ? 0xFFFFFFFFFFFFFFFFull : 0xFFFFFFFFull) wide:w64]) ]];
        b1 = [self emit:SpvOpSelect type:ty args:@[ @(m1), @([self.spv constant:ty bits:1 wide:w64]), @(b) ]];
        }
    if (spvSigned(t) && op == SpvOpSDiv)
        {
        uint32_t sg = [self.spv typeIntSigned:w64 ? 64 : 32];
        uint32_t sa = [self emit:SpvOpBitcast type:sg args:@[ @(a) ]];
        uint32_t sb = [self emit:SpvOpBitcast type:sg args:@[ @(b1) ]];
        uint32_t r = [self emit:SpvOpSDiv type:sg args:@[ @(sa), @(sb) ]];
        uint32_t qu = [self emit:SpvOpBitcast type:ty args:@[ @(r) ]];
        uint32_t ng = [self emit:SpvOpISub type:ty args:@[ @([self.spv constant:ty bits:0 wide:w64]), @(a) ]];
        [self setResult:i to:[self spvCanon:[self emit:SpvOpSelect type:ty args:@[ @(m1), @(ng), @(qu) ]] type:t]];
        return YES;
        }
    // A signed REMAINDER is not OpSRem. The NVIDIA Vulkan driver reads the
    // operand type's signedness as the operation's and computes the UNSIGNED
    // remainder: par_gpu_wide_div's `s % sd` with sd negative comes back
    // 2488825656611424 where the CPU and the CUDA path of the same IR give
    // 1175, at 32 and at 64 bits, with the division itself right (bug 649).
    // C defines `a % b` as `a - (a/b)*b`, and the division is right on every
    // driver measured, so that is what is emitted.
    if (spvSigned(t) && op == SpvOpSRem)
        {
        uint32_t sg = [self.spv typeIntSigned:w64 ? 64 : 32];
        uint32_t sa = [self emit:SpvOpBitcast type:sg args:@[ @(a) ]];
        uint32_t sb = [self emit:SpvOpBitcast type:sg args:@[ @(b1) ]];
        uint32_t q = [self emit:SpvOpSDiv type:sg args:@[ @(sa), @(sb) ]];
        uint32_t qu = [self emit:SpvOpBitcast type:ty args:@[ @(q) ]];
        uint32_t p = [self emit:SpvOpIMul type:ty args:@[ @(qu), @(b1) ]];
        [self setResult:i to:[self spvCanon:[self emit:SpvOpISub type:ty args:@[ @(a), @(p) ]] type:t]];
        return YES;
        }
    uint32_t r = [self emit:op type:ty args:@[ @(a), @(b) ]];
    // Correctly rounded, but a driver may still fuse a multiply and the add
    // after it into one rounding unless the result says NoContraction: the
    // Raspberry Pi 5's V3D did, and a Mandelbrot whose goal is accuracy
    // counted 882 more iterations than the CPU (2026-11-07).
    if (!self.fast && (op == SpvOpFAdd || op == SpvOpFSub || op == SpvOpFMul))
        spvOp(self.spv.decos, SpvOpDecorate, @[ @(r), @(SpvDecNoContraction) ]);
    [self setResult:i to:[self spvCanon:r type:t]];
    return YES;
    }

- (BOOL)spvCompare:(XTIRInsn*)i
    {
    XTIRType* t = [self typeOf:i.operands[0].kind == XTIROperandKindUse ? i.operands[0].valueId
                                                                        : i.operands[1].valueId];
    if (!t)
        return NO;
    int bk = XTIRParBoolImmCompare(i, t);
    if (bk >= 0)
        {
        [self setResult:i to:[self.spv constBool:bk != 0]];
        return YES;
        }
    // A bool compared with an integer, or by order: its 0 or 1, as the port.
    XTIRType* bt = XTIRParBoolCompareType(i, i.operands[0].kind == XTIROperandKindUse ? [self typeOf:i.operands[0].valueId] : nil,
                                          i.operands[1].kind == XTIROperandKindUse ? [self typeOf:i.operands[1].valueId] : nil);
    if (bt)
        t = bt;
    uint32_t a = [self value:i.operands[0] type:t];
    uint32_t b = [self value:i.operands[1] type:t];
    if (bt)
        {
        a = a ? [self boolInt:i.operands[0] value:a type:t] : 0;
        b = b ? [self boolInt:i.operands[1] value:b type:t] : 0;
        }
    if (!a || !b)
        return NO;
    uint32_t op;
    if (i.opcode == XTIROpFCmp)
        {
        static const uint32_t fops[] = { SpvOpFOrdEqual, SpvOpFUnordNotEqual, SpvOpFOrdLessThan,
                                         SpvOpFOrdGreaterThan, SpvOpFOrdLessThanEqual, SpvOpFOrdGreaterThanEqual };
        if (i.predicate > XTIRFCmpOGE)
            return NO;
        op = fops[i.predicate];
        if ([XTIRParMSL keepSubnormals] && t.kind == XTIRTypeKindF32)
            {
            // > and >= are < and <= the other way round.
            static NSString* const sops[] = { @"xcFeqRn", @"xcFneRn", @"xcFltRn", @"xcFltRn", @"xcFleRn", @"xcFleRn" };
            uint32_t fid = [self spvHelperId:sops[i.predicate]];
            if (!fid)
                {
                [self because:@"it computes in bf16 or another pack whose values reach below float's normal range, "
                              @"and its GPU version has no float comparison that keeps them"];
                return NO;
                }
            BOOL swap = i.predicate == XTIRFCmpOGT || i.predicate == XTIRFCmpOGE;
            [self setResult:i to:[self emit:SpvOpFunctionCall type:[self.spv typeBool]
                                       args:@[ @(fid), @(swap ? b : a), @(swap ? a : b) ]]];
            return YES;
            }
        }
    else
        {
        static const uint32_t iops[] = { SpvOpIEqual, SpvOpINotEqual, SpvOpSLessThan, SpvOpSGreaterThan,
                                         SpvOpSLessThanEqual, SpvOpSGreaterThanEqual, SpvOpULessThan,
                                         SpvOpUGreaterThan, SpvOpULessThanEqual, SpvOpUGreaterThanEqual };
        if (i.predicate > XTIRICmpUGE)
            return NO;
        op = iops[i.predicate];
        if (t.kind == XTIRTypeKindBool)
            {
            if (i.predicate == XTIRICmpEQ)
                op = SpvOpLogicalEqual;
            else if (i.predicate == XTIRICmpNE)
                op = SpvOpLogicalNotEqual;
            else
                return NO;
            }
        }
    uint32_t r = [self emit:op type:[self.spv typeBool] args:@[ @(a), @(b) ]];
    // The full form's entry and latch tests (spvFullCmps): true and false
    // there, as they are anyway when every thread has its one item.
    NSString* fc = self.fullC && i.result ? self.fullCmps[@(i.result.valueId)] : nil;
    if ([fc isEqualToString:@"h"])
        r = [self emit:SpvOpLogicalOr type:[self.spv typeBool] args:@[ @(self.fullC), @(r) ]];
    else if (fc)
        r = [self emit:SpvOpLogicalAnd type:[self.spv typeBool]
                  args:@[ @([self emit:SpvOpLogicalNot type:[self.spv typeBool] args:@[ @(self.fullC) ]]), @(r) ]];
    [self setResult:i to:r];
    return YES;
    }

- (BOOL)spvConvert:(XTIRInsn*)i
    {
    XTIRType* rt = i.result.type;
    XTIRType* st = i.operands[0].kind == XTIROperandKindUse ? [self typeOf:i.operands[0].valueId] : rt;
    if (i.operands[0].kind == XTIROperandKindUse)
        st = [self spvValType:i.operands[0].valueId type:st];
    uint32_t a = [self value:i.operands[0] type:st];
    uint32_t ty = [self spvType:rt];
    if (!a || !ty || ![self spvType:st])
        return NO;
    BOOL sameWidth = st.byteWidth == rt.byteWidth;
    uint32_t v = 0;
    if (st.kind == XTIRTypeKindBool && rt.kind != XTIRTypeKindBool)
        {
        // true is 1, false 0, in the result's type.
        XTIROperand* one = [XTIROperand immIWithType:rt value:1];
        XTIROperand* zero = [XTIROperand immIWithType:rt value:0];
        if (spvIsFloat(rt))
            return NO;
        v = [self emit:SpvOpSelect type:ty args:@[ @(a), @([self value:one type:rt]), @([self value:zero type:rt]) ]];
        }
    else if (rt.kind == XTIRTypeKindBool)
        {
        if (st.kind == XTIRTypeKindBool)
            v = a;
        else if (spvIsFloat(st))
            return NO;
        else
            v = [self emit:SpvOpINotEqual type:ty
                      args:@[ @(a), @([self value:[XTIROperand immIWithType:st value:0] type:st]) ]];
        }
    else
        {
        // Integers: the source as its 32- or 64-bit value with the
        // extension the opcode asks for, converted to the result's width,
        // then wrapped to a narrow result.
        uint32_t sb = spvNarrowBits(st);
        BOOL sWide = st.kind == XTIRTypeKindI64 || st.kind == XTIRTypeKindU64;
        BOOL rWide = rt.kind == XTIRTypeKindI64 || rt.kind == XTIRTypeKindU64;
        uint32_t i32 = [self.spv typeInt:32];
        switch (i.opcode)
            {
            case XTIROpZExt: case XTIROpSExt: case XTIROpTrunc: case XTIROpCopy:
                {
                if (spvIsFloat(st) || spvIsFloat(rt))
                    {
                    if (i.opcode != XTIROpCopy)
                        return NO;
                    if (spvIsFloat(st) && spvIsFloat(rt))
                        v = sameWidth ? a : [self emit:SpvOpFConvert type:ty args:@[ @(a) ]];
                    else if (spvIsFloat(rt))
                        v = [self emit:spvSigned(st) ? SpvOpConvertSToF : SpvOpConvertUToF type:ty args:@[ @(a) ]];
                    else
                        v = [self spvCanon:[self emit:spvSigned(rt) ? SpvOpConvertFToS : SpvOpConvertFToU type:ty
                                                 args:@[ @(a) ]] type:rt];
                    break;
                    }
                BOOL extSigned = i.opcode == XTIROpSExt || (i.opcode != XTIROpZExt && spvSigned(st));
                uint32_t x = a;
                if (sb && extSigned != spvNarrowSigned(st))
                    {
                    // Reread the narrow bits with the other signedness.
                    XTIRType* as = extSigned ? (sb == 8 ? [XTIRType i8Type] : [XTIRType i16Type])
                                             : (sb == 8 ? [XTIRType u8Type] : [XTIRType u16Type]);
                    x = [self spvCanon:x type:as];
                    }
                if (sWide != rWide)
                    x = [self emit:rWide ? (extSigned ? SpvOpSConvert : SpvOpUConvert) : SpvOpUConvert
                              type:rWide ? [self.spv typeInt:64] : i32 args:@[ @(x) ]];
                v = [self spvCanon:x type:rt];
                break;
                }
            case XTIROpSIToFp: v = [self emit:SpvOpConvertSToF type:ty args:@[ @(a) ]]; break;
            case XTIROpUIToFp: v = [self emit:SpvOpConvertUToF type:ty args:@[ @(a) ]]; break;
            case XTIROpFpToSI: case XTIROpFpToUI:
                // A conversion float-range proved in range (`unchecked`) is
                // the plain one, as on the CPU. As the port.
                if (i.predicate == XTIRConvUnchecked)
                    v = [self spvCanon:[self emit:i.opcode == XTIROpFpToSI ? SpvOpConvertFToS : SpvOpConvertFToU type:ty args:@[ @(a) ]] type:rt];
                else
                    v = [self spvFpToInt:st result:rt type:ty value:a signed:i.opcode == XTIROpFpToSI];
                break;
            default:
                return NO;
            }
        }
    [self setResult:i to:v];
    return YES;
    }

// A maths call by name: its GLSL.std.450 instruction, or 0 when it has none
// here (or none that is exact, for an accuracy block).
- (uint32_t)glslFor:(NSString*)callee type:(XTIRType*)t
    {
    NSString* m = spvBareName(callee);
    BOOL f = spvIsFloat(t);
    if ([m isEqualToString:@"floor"]) return f ? GlslFloor : 0;
    if ([m isEqualToString:@"abs"] || [m isEqualToString:@"fabs"]) return f ? GlslFAbs : spvSigned(t) ? GlslSAbs : 0;
    if ([m isEqualToString:@"min"]) return f ? GlslFMin : spvSigned(t) ? GlslSMin : GlslUMin;
    if ([m isEqualToString:@"max"]) return f ? GlslFMax : spvSigned(t) ? GlslSMax : GlslUMax;
    if (!self.fast)
        return 0;
    // Approximate on Vulkan: a speed block only.
    if ([m isEqualToString:@"sqrt"]) return GlslSqrt;
    if ([m isEqualToString:@"sin"]) return GlslSin;
    if ([m isEqualToString:@"cos"]) return GlslCos;
    if ([m isEqualToString:@"exp"]) return GlslExp;
    if ([m isEqualToString:@"ln"] || [m isEqualToString:@"log"]) return GlslLog;
    if ([m isEqualToString:@"pow"]) return GlslPow;
    if ([m isEqualToString:@"fma"]) return GlslFma;
    return 0;
    }

- (BOOL)spvIsMaths:(NSString*)callee
    {
    NSString* m = spvBareName(callee);
    return [@[ @"sqrt", @"sin", @"cos", @"exp", @"ln", @"log", @"pow", @"floor", @"fma", @"abs", @"fabs", @"min",
               @"max" ] containsObject:m];
    }

// The SPIR-V function of a function of the program the kernel calls,
// printing it once as a helper; 0 (with the reason) when it cannot be.
- (uint32_t)spvHelperId:(NSString*)callee
    {
    NSNumber* fid = self.spvHelpers[callee];
    if (fid)
        return fid.unsignedIntValue;
    XTIRFunction* target = nil;
    for (XTIRFunction* g in self.module.functions)
        if ([g.name isEqualToString:callee])
            target = g;
    if (!target)
        return 0;
    XTIRParMSL* h = [XTIRParMSL new];
    h.module = self.module;
    h.fn = target;
    h.helperMode = YES;
    h.fast = self.fast;
    h.spv = self.spv;
    h.spvHelpers = self.spvHelpers;
    h.tables = self.tables;
    h.spvTableVar = self.spvTableVar;
    h.spvTableComp = self.spvTableComp;
    h.spvTblWg = self.spvTblWg;
    h.globals = self.globals;
    h.bufVar = self.bufVar;
    h.wordBufs = self.wordBufs;
    h.byteBufs = self.byteBufs;
    uint32_t f = [h spvHelper];
    if (!f)
        {
        [self because:[self callFailed:callee helper:h]];
        return 0;
        }
    self.spvHelpers[callee] = @(f);
    return f;
    }

- (BOOL)spvCall:(XTIRInsn*)i
    {
    XTIRSymbol* sym = [self.module symbolForId:i.operands[0].symbolId];
    NSString* callee = sym.name;
    if ([callee isEqualToString:@"_xtc_sinit_run"] || [callee hasSuffix:@"$init"])
        return YES;
    // An integer divide by zero: raise the flag word with the site's code; the
    // host reports the error after the dispatch. As the port.
    if ([callee isEqualToString:@"_xt_div_zero"] && self.usesDz && !self.helperMode && self.dzVar)
        {
        NSString* code = (i.operands.count > 1 && i.operands[1].kind == XTIROperandKindUse)
                             ? self.dzSites[@(i.operands[1].valueId)] : nil;
        if (!code)
            return NO;
        // The thread's first lowers its site's word to the thread's index: min
        // with 0xFFFFFFFF once it has, which leaves the word as it is
        // (#1926). One id at a time, in the port's order.
        NSInteger k = [self dzIndexOf:i.operands[1].valueId];
        if (k < 0 || !self.dzHit)
            return NO;
        XTSpvModule* dm = self.spv;
        uint32_t u32t = [dm typeInt:32];
        uint32_t boolT = [dm typeBool];
        uint32_t had = [self emit:SpvOpLoad type:boolT args:@[ @(self.dzHit) ]];
        uint32_t ones = [dm u32:0xFFFFFFFFu];
        uint32_t v = [self emit:SpvOpSelect type:u32t args:@[ @(had), @(ones), @(self.dzTid) ]];
        uint32_t pt = [dm pointer:SpvStorageStorageBuffer to:u32t];
        uint32_t zero = [dm u32:0];
        uint32_t kc = [dm u32:(uint32_t)k];
        uint32_t at = [self emit:SpvOpAccessChain type:pt args:@[ @(self.dzVar), @(zero), @(kc) ]];
        uint32_t dev = [dm u32:1];
        [self emit:SpvOpAtomicUMin type:u32t args:@[ @(at), @(dev), @(zero), @(v) ]];
        uint32_t yes = [dm constBool:YES];
        [self emit:SpvOpStore words:@[ @(self.dzHit), @(yes) ]];
        return YES;
        }
    XTIRType* rt = i.result.type;
    // Under :goal(accuracy) an accuracy block's exp, ln, pow and tanh are the
    // deterministic routines (#2107).
    if (!self.fast)
        {
        NSString* det = XTIRParDetMathName(callee, rt);
        if (det)
            callee = det;
        }
    BOOL isVoid = !rt || rt.kind == XTIRTypeKindMemory;
    NSMutableArray<NSNumber*>* args = [NSMutableArray array];
    NSMutableArray<XTIRType*>* argTypes = [NSMutableArray array];
    for (NSUInteger k = 1; k < i.operands.count; k++)
        {
        XTIROperand* o = i.operands[k];
        if (o.kind == XTIROperandKindUse && [self typeOf:o.valueId].kind == XTIRTypeKindMemory)
            continue;
        XTIRType* at = o.kind == XTIROperandKindUse ? [self typeOf:o.valueId] : rt;
        uint32_t v = [self value:o type:at];
        if (!v)
            return NO;
        [args addObject:@(v)];
        [argTypes addObject:at];
        }
    // A float's bits and back (ParSoftFloat.xc): a bit cast.
    // FloatPack.xc's the same.
    if (([callee isEqualToString:@"xcF32Bits"] || [callee isEqualToString:@"xcF32FromBits"]
         || [callee isEqualToString:@"_xt_fpk_bits"] || [callee isEqualToString:@"_xt_fpk_float"]) && args.count == 1)
        {
        [self setResult:i to:[self emit:SpvOpBitcast type:[self spvType:rt] args:@[ args[0] ]]];
        return YES;
        }
    if ([self spvIsMaths:callee])
        {
        if (isVoid || !args.count)
            return NO;
        // GLSL.std.450's Sin, Cos, Exp, Log and Pow take 16- and 32-bit floats
        // only: on an f64 the module is invalid, and a driver may crash
        // compiling it (#1994). The block stays on the CPU. As the port.
        if (rt.kind == XTIRTypeKindF64 &&
            [@[ @"sin", @"cos", @"exp", @"ln", @"log", @"pow" ] containsObject:spvBareName(callee)])
            {
            [self because:[NSString stringWithFormat:@"it calls %@ on f64 values, which a Vulkan GPU has only for "
                                                     @"16- and 32-bit floats", spvShownName(callee)]];
            return NO;
            }
        uint32_t g = [self glslFor:callee type:rt];
        // An accuracy block's square root: correctly rounded in integer
        // arithmetic (ParSoftFloat.xc).
        if (!g && !self.fast && rt.kind == XTIRTypeKindF32 && [spvBareName(callee) isEqualToString:@"sqrt"])
            {
            uint32_t fid = [self spvHelperId:@"xcFsqrtRn"];
            if (fid)
                {
                [self setResult:i to:[self emit:SpvOpFunctionCall type:[self spvType:rt]
                                           args:@[ @(fid), args[0] ]]];
                return YES;
                }
            }
        if (!g)
            {
            [self because:[NSString stringWithFormat:@"it calls %@, which a Vulkan GPU has only in an approximate "
                                                     @"form, and the block's goal is accuracy", spvShownName(callee)]];
            return NO;
            }
        NSMutableArray* a = [NSMutableArray arrayWithObjects:@([self.spv glslImport]), @(g), nil];
        [a addObjectsFromArray:args];
        uint32_t v = [self emit:SpvOpExtInst type:[self spvType:rt] args:a];
        // abs of a narrow signed value wraps as the CPU's does (abs of -128
        // as an i8 is -128).
        if (g == GlslSAbs)
            v = [self spvCanon:v type:rt];
        [self setResult:i to:v];
        return YES;
        }
    // A function of the program: printed once, as a SPIR-V function.
    uint32_t f = [self spvHelperId:callee];
    if (!f)
        return NO;
    NSNumber* fid = @(f);
    uint32_t ret = isVoid ? [self.spv typeVoid] : [self spvType:rt];
    if (!ret)
        return NO;
    NSMutableArray* a = [NSMutableArray arrayWithObject:fid];
    [a addObjectsFromArray:args];
    uint32_t r = [self emit:SpvOpFunctionCall type:ret args:a];
    if (!isVoid)
        [self setResult:i to:r];
    return YES;
    }

// A pointer value's recipe from `base` plus one more step.
- (XTSpvRecipe*)recipeFrom:(XTSpvRecipe*)b
    {
    XTSpvRecipe* r = [XTSpvRecipe new];
    r.base = b.base;
    r.storage = b.storage;
    r.members = b.members;
    r.indexVar = b.indexVar;
    r.indexType = b.indexType;
    r.pointee = b.pointee;
    r.readOnly = b.readOnly;
    r.words = b.words;
    r.bytes = b.bytes;
    r.wordShift = b.wordShift;
    r.local = b.local;
    r.runArray = b.runArray;
    return r;
    }

// The storage buffer of an array reduction's array, by field (#143): keys of
// their own beside the captured arrays' (k) and the globals' (-1 - g).
static NSNumber* spvArrKey(NSUInteger k)
    {
    return @(100000 + (NSInteger)k);
    }
// The workgroup copy of that array, when it has one.
static NSNumber* spvArrTgKey(NSUInteger k)
    {
    return @(200000 + (NSInteger)k);
    }

// An array reduction's array fits a workgroup copy: at most 16 KB of 32-bit
// elements, as on Metal and CUDA (#143). As the port's spvArrTg.
static BOOL spvArrTg(NSString* w)
    {
    return w.length > 2 && XTParArrElems(w) * 4 <= 16384;
    }

// The atomic for field k's array reduction: + | & ^, or a min or max, signed
// over i32 (#143). As the port's spvArrOp.
- (uint32_t)spvArrOp:(NSInteger)k
    {
    NSString* w = [XTIRParMSL arrayReductionOf:(NSUInteger)k];
    unichar c = [w characterAtIndex:0];
    if (w.length > 2 && c == 'm')
        {
        BOOL sgn = self.objLayout.fields[(NSUInteger)k].type.pointeeType.kind == XTIRTypeKindI32;
        if ([w characterAtIndex:1] == 'i')
            return sgn ? SpvOpAtomicSMin : SpvOpAtomicUMin;
        return sgn ? SpvOpAtomicSMax : SpvOpAtomicUMax;
        }
    return c == '+' ? SpvOpAtomicIAdd : c == '|' ? SpvOpAtomicOr : c == '&' ? SpvOpAtomicAnd : SpvOpAtomicXor;
    }

// The bits of the identity a workgroup copy starts from (#143).
- (uint64_t)spvArrIdBits:(NSInteger)k
    {
    NSString* w = [XTIRParMSL arrayReductionOf:(NSUInteger)k];
    if (w.length > 2 && [w characterAtIndex:0] == 'm')
        {
        BOOL sgn = self.objLayout.fields[(NSUInteger)k].type.pointeeType.kind == XTIRTypeKindI32;
        if ([w characterAtIndex:1] == 'i')
            return sgn ? 0x7FFFFFFFull : 0xFFFFFFFFull;
        return sgn ? 0x80000000ull : 0;
        }
    return [w characterAtIndex:0] == '&' ? 0xFFFFFFFFull : 0;
    }

// The workgroup copies of the arrays spvArrTg takes (#143): part 1 fills,
// part 2 folds. As the port's spvArrTgCode.
- (void)spvArrTgCode:(uint32_t)lidV part:(int)part
    {
    XTSpvModule* m = self.spv;
    uint32_t u32t = [m typeInt:32];
    uint32_t boolT = [m typeBool];
    uint32_t uvec3 = [m cached:@"uvec3" op:SpvOpTypeVector words:@[ @(u32t), @3 ] resultFirst:YES];
    uint32_t scope = [m u32:2];      // Workgroup
    uint32_t sem = [m u32:0x108];    // AcquireRelease | WorkgroupMemory
    BOOL any = NO;
    uint32_t lid32 = 0;
    for (NSUInteger k = 0; self.arrUsed && k < self.objLayout.fields.count; k++)
        {
        NSString* aw = [self.arrUsed containsIndex:k] ? [XTIRParMSL arrayReductionOf:k] : nil;
        if (!aw || !spvArrTg(aw))
            continue;
        uint32_t n = (uint32_t)XTParArrElems(aw);
        uint32_t et = [self spvType:self.objLayout.fields[k].type.pointeeType];
        uint32_t ta = [self.bufVar[spvArrTgKey(k)] unsignedIntValue];
        uint32_t av = [self.bufVar[spvArrKey(k)] unsignedIntValue];
        uint32_t idv = [m constant:et bits:[self spvArrIdBits:(NSInteger)k] wide:NO];
        uint32_t op = [self spvArrOp:(NSInteger)k];
        uint32_t pW = [m pointer:SpvStorageWorkgroup to:et];
        uint32_t pS = [m pointer:SpvStorageStorageBuffer to:et];
        if (!any)
            {
            any = YES;
            if (part == 2)
                [self emit:SpvOpControlBarrier words:@[ @(scope), @(scope), @(sem) ]];
            uint32_t lidv = [self emit:SpvOpLoad type:uvec3 args:@[ @(lidV) ]];
            lid32 = [self emit:SpvOpCompositeExtract type:u32t args:@[ @(lidv), @0 ]];
            }
        uint32_t nc = [m u32:n];
        for (uint32_t j = 0; j * 256 < n; j++)
            {
            uint32_t idx = j == 0 ? lid32 : [self emit:SpvOpIAdd type:u32t args:@[ @(lid32), @([m u32:j * 256]) ]];
            BOOL partial = (j + 1) * 256 > n;
            uint32_t mrg = 0;
            if (partial)
                {
                uint32_t cin = [self emit:SpvOpULessThan type:boolT args:@[ @(idx), @(nc) ]];
                uint32_t body = [self label];
                mrg = [self label];
                [self emit:SpvOpSelectionMerge words:@[ @(mrg), @0 ]];
                [self emit:SpvOpBranchConditional words:@[ @(cin), @(body), @(mrg) ]];
                [self place:body];
                }
            uint32_t pw = [self emit:SpvOpAccessChain type:pW args:@[ @(ta), @(idx) ]];
            if (part == 1)
                [self emit:SpvOpStore words:@[ @(pw), @(idv) ]];
            else
                {
                uint32_t v = [self emit:SpvOpLoad type:et args:@[ @(pw) ]];
                uint32_t ch = [self emit:SpvOpINotEqual type:boolT args:@[ @(v), @(idv) ]];
                uint32_t fb = [self label];
                uint32_t fm = [self label];
                [self emit:SpvOpSelectionMerge words:@[ @(fm), @0 ]];
                [self emit:SpvOpBranchConditional words:@[ @(ch), @(fb), @(fm) ]];
                [self place:fb];
                uint32_t pg = [self emit:SpvOpAccessChain type:pS args:@[ @(av), @([m u32:0]), @(idx) ]];
                [self emit:op type:et args:@[ @(pg), @([m u32:1]), @([m u32:0]), @(v) ]];
                [self emit:SpvOpBranch words:@[ @(fm) ]];
                [self place:fm];
                }
            if (partial)
                {
                [self emit:SpvOpBranch words:@[ @(mrg) ]];
                [self place:mrg];
                }
            }
        }
    if (any && part == 1)
        [self emit:SpvOpControlBarrier words:@[ @(scope), @(scope), @(sem) ]];
    }

// An update a[k] = a[k] op x of an array reduction (arrMatch: has just
// matched it, #143): one atomic on the array's element, Device scope,
// relaxed. As the port's spvArrStore.
- (BOOL)spvArrayStore:(XTIRInsn*)st field:(NSInteger)k x:(XTIROperand*)xo
    {
    NSString* w = [XTIRParMSL arrayReductionOf:(NSUInteger)k];
    XTIROperand* a = st.operands[0];
    if (!w.length || a.kind != XTIROperandKindUse)
        return NO;
    XTSpvRecipe* r = self.sf.recipeOf[@(a.valueId)];
    if (!r)
        return NO;
    uint32_t t = [self spvType:r.pointee];
    uint32_t v = [self value:xo type:r.pointee];
    uint32_t p = [self address:r];
    if (!t || !v || !p)
        return NO;
    uint32_t op = [self spvArrOp:k];
    uint32_t scope = [self.spv u32:1];   // Device
    uint32_t sem = [self.spv u32:0];     // relaxed
    // An array of at most 16 KB: the workgroup's copy, at the element's index
    // (spvArrTgCode:part:).
    if (spvArrTg(w))
        {
        NSNumber* tv = self.bufVar[spvArrTgKey((NSUInteger)k)];
        if (!tv)
            return NO;
        uint32_t idx = r.indexVar ? [self emit:SpvOpLoad type:r.indexType args:@[ @(r.indexVar) ]] : [self.spv u32:0];
        uint32_t pw = [self emit:SpvOpAccessChain type:[self.spv pointer:SpvStorageWorkgroup to:t] args:@[ tv, @(idx) ]];
        [self emit:op type:t args:@[ @(pw), @([self.spv u32:2]), @(sem), @(v) ]];
        return YES;
        }
    [self emit:op type:t args:@[ @(p), @(scope), @(sem), @(v) ]];
    return YES;
    }

- (BOOL)spvStatement:(XTIRInsn*)i
    {
    XTIRType* rt = i.result.type;
    // An array reduction's update (arrayCheck, #143): its load and operation
    // print as nothing, its store as one atomic.
    if (!self.helperMode && self.arrSkip)
        {
        if (i.result && [self.arrSkip containsObject:@(i.result.valueId)])
            return YES;
        NSInteger fk = 0;
        XTIRValueId ldv = 0, binv = 0;
        XTIROperand* x = nil;
        if (i.opcode == XTIROpStore && ([self arrMatch:i field:&fk load:&ldv op:&binv x:&x] || [self arrMinMaxStore:i field:&fk x:&x]))
            return [self spvArrayStore:i field:fk x:x];
        }
    // A value nothing reads, from an instruction with no other effect.
    if (i.result && rt.kind != XTIRTypeKindMemory && ![self.sf.used containsObject:@(i.result.valueId)] &&
        i.opcode != XTIROpCall && i.opcode != XTIROpStore)
        return YES;
    switch (i.opcode)
        {
        case XTIROpConst:
            {
            uint32_t v = [self value:i.operands[0] type:rt];
            if (!v)
                return NO;
            [self setResult:i to:v];
            return YES;
            }
        case XTIROpAdd: case XTIROpSub: case XTIROpMul: case XTIROpUDiv: case XTIROpSDiv:
        case XTIROpURem: case XTIROpSRem: case XTIROpAnd: case XTIROpOr: case XTIROpXor:
        case XTIROpShl: case XTIROpLShr: case XTIROpAShr:
        case XTIROpFAdd: case XTIROpFSub: case XTIROpFMul: case XTIROpFDiv:
            return [self spvBinary:i];
        case XTIROpNot:
            {
            uint32_t a = [self value:i.operands[0] type:rt];
            // A bool operand of an integer ~: its 0 or 1 first. As the port.
            if (a && rt.kind != XTIRTypeKindBool)
                a = [self boolInt:i.operands[0] value:a type:rt];
            if (!a)
                return NO;
            [self setResult:i to:[self spvCanon:[self emit:rt.kind == XTIRTypeKindBool ? SpvOpLogicalNot : SpvOpNot
                                                       type:[self spvType:rt] args:@[ @(a) ]] type:rt]];
            return YES;
            }
        case XTIROpNeg:
        case XTIROpFNeg:
            {
            uint32_t a = [self value:i.operands[0] type:rt];
            if (a && !spvIsFloat(rt))
                a = [self boolInt:i.operands[0] value:a type:rt];
            if (!a)
                return NO;
            [self setResult:i to:[self spvCanon:[self emit:spvIsFloat(rt) ? SpvOpFNegate : SpvOpSNegate
                                                       type:[self spvType:rt] args:@[ @(a) ]] type:rt]];
            return YES;
            }
        case XTIROpFSqrt:
            {
            uint32_t a = [self value:i.operands[0] type:rt];
            if (!a)
                return NO;
            if (!self.fast)
                {
                // Correctly rounded in integer arithmetic (ParSoftFloat.xc).
                uint32_t fid = rt.kind == XTIRTypeKindF32 ? [self spvHelperId:@"xcFsqrtRn"] : 0;
                if (!fid)
                    {
                    [self because:@"it takes a square root, which a Vulkan GPU does not round exactly, and the "
                                  @"block's goal is accuracy"];
                    return NO;
                    }
                [self setResult:i to:[self emit:SpvOpFunctionCall type:[self spvType:rt] args:@[ @(fid), @(a) ]]];
                return YES;
                }
            [self setResult:i to:[self emit:SpvOpExtInst type:[self spvType:rt]
                                       args:@[ @([self.spv glslImport]), @(GlslSqrt), @(a) ]]];
            return YES;
            }
        case XTIROpICmp:
        case XTIROpFCmp:
            return [self spvCompare:i];
        case XTIROpZExt: case XTIROpSExt: case XTIROpTrunc: case XTIROpSIToFp: case XTIROpUIToFp:
        case XTIROpFpToSI: case XTIROpFpToUI: case XTIROpCopy:
            return [self spvConvert:i];
        case XTIROpSelect:
            {
            uint32_t c = [self value:i.operands[0] type:nil];
            // An integer condition is true when not zero: OpSelect takes a
            // bool only (a `(bool)` of a byte is folded into its Select). As
            // the port.
            XTIRType* ct = i.operands[0].kind == XTIROperandKindUse ? [self typeOf:i.operands[0].valueId] : nil;
            if (c && ct && ct.kind != XTIRTypeKindBool)
                {
                uint32_t z = [self value:[XTIROperand immIWithType:ct value:0] type:ct];
                if (!z)
                    return NO;
                c = [self emit:SpvOpINotEqual type:[self.spv typeBool] args:@[ @(c), @(z) ]];
                }
            uint32_t a = [self value:i.operands[1] type:rt];
            uint32_t b = [self value:i.operands[2] type:rt];
            // A bool arm of a Select of bytes (a `(u8)` of a comparison is
            // dropped): 1 or 0. As the port.
            if (rt.kind != XTIRTypeKindBool)
                for (NSUInteger k = 1; k <= 2; k++)
                    {
                    XTIROperand* o = i.operands[k];
                    if (o.kind != XTIROperandKindUse || [self spvValType:o.valueId type:[self typeOf:o.valueId]].kind != XTIRTypeKindBool
                        || !(k == 1 ? a : b))
                        continue;
                    uint32_t one = [self value:[XTIROperand immIWithType:rt value:1] type:rt];
                    uint32_t zero = [self value:[XTIROperand immIWithType:rt value:0] type:rt];
                    if (!one || !zero)
                        return NO;
                    uint32_t s = [self emit:SpvOpSelect type:[self spvType:rt] args:@[ @(k == 1 ? a : b), @(one), @(zero) ]];
                    if (k == 1) a = s; else b = s;
                    }
            if (!c || !a || !b)
                return NO;
            [self setResult:i to:[self emit:SpvOpSelect type:[self spvType:rt] args:@[ @(c), @(a), @(b) ]]];
            return YES;
            }
        case XTIROpFieldAddr:
            {
            NSInteger k = [self selfFieldOf:[XTIROperand useWithValueId:i.result.valueId]];
            if (k >= 0)
                {
                // The slot of a captured array: only ever loaded, as the buffer.
                if (self.objLayout.fields[(NSUInteger)k].type.kind == XTIRTypeKindPtr)
                    return YES;
                NSNumber* m = self.memberOf[@(k)];
                if (!m)
                    return NO;
                XTSpvRecipe* r = [XTSpvRecipe new];
                r.base = self.localObj;
                r.storage = SpvStorageFunction;
                r.members = @[ @([self.spv u32:m.unsignedIntValue]) ];
                r.pointee = self.objLayout.fields[(NSUInteger)k].type;
                // The 32-bit span form holds lo and hi as u32.
                if (self.span32 && (k == 1 || k == 2))
                    r.pointee = [XTIRType u32Type];
                NSNumber* sh = self.narrowShiftOf[@(k)];
                if (sh)
                    r.wordShift = sh.unsignedIntValue + 1;
                self.sf.recipeOf[@(i.result.valueId)] = r;
                return YES;
                }
            // A field of a struct element: not in this cut.
            return NO;
            }
        case XTIROpElementAddr:
            {
            XTSpvRecipe* b = i.operands[0].kind == XTIROperandKindUse ? self.sf.recipeOf[@(i.operands[0].valueId)]
                                                                      : nil;
            if (!b || !rt.pointeeType)
                return NO;
            // A work item's array holds one slot per element of its own type:
            // an index by any other width would land elsewhere.
            if (b.local && rt.pointeeType.byteWidth != b.pointee.byteWidth)
                return NO;
            // A constant index is 64-bit unless it is a 32-bit one (a field's
            // word in an array of structs): the 32-bit span form then needs
            // no 64-bit integer for it.
            XTIRType* it = i.operands[1].kind == XTIROperandKindUse ? [self typeOf:i.operands[1].valueId]
                                                                    : [XTIRType i64Type];
            if (i.operands[1].kind == XTIROperandKindImmI && i.operands[1].type &&
                (i.operands[1].type.kind == XTIRTypeKindU32 || i.operands[1].type.kind == XTIRTypeKindI32))
                it = i.operands[1].type;
            uint32_t ity = [self spvType:it];
            uint32_t idx = [self value:i.operands[1] type:it];
            if (!ity || !idx || spvIsFloat(it) || it.kind == XTIRTypeKindBool)
                return NO;
            XTSpvRecipe* r = [self recipeFrom:b];
            r.pointee = rt.pointeeType;
            if (b.indexVar)
                {
                // An index on an index: add them (in the first one's type).
                uint32_t prev = [self emit:SpvOpLoad type:b.indexType args:@[ @(b.indexVar) ]];
                if (b.indexType != ity)
                    idx = [self emit:spvSigned(it) ? SpvOpSConvert : SpvOpUConvert type:b.indexType args:@[ @(idx) ]];
                idx = [self emit:SpvOpIAdd type:b.indexType args:@[ @(prev), @(idx) ]];
                ity = b.indexType;
                }
            else if (b.storage == SpvStorageFunction && !b.local)
                return NO;   // an element of a field of the object: not in this cut
            r.indexVar = [self localVar:ity];
            r.indexType = ity;
            [self emit:SpvOpStore words:@[ @(r.indexVar), @(idx) ]];
            self.sf.recipeOf[@(i.result.valueId)] = r;
            return YES;
            }
        case XTIROpBitcast:
            {
            if (rt.kind == XTIRTypeKindPtr)
                {
                XTSpvRecipe* b = i.operands[0].kind == XTIROperandKindUse
                                     ? self.sf.recipeOf[@(i.operands[0].valueId)] : nil;
                if (!b || b.pointee.byteWidth != rt.pointeeType.byteWidth ||
                    [self spvType:b.pointee] != [self spvType:rt.pointeeType])
                    return NO;
                self.sf.recipeOf[@(i.result.valueId)] = b;
                return YES;
                }
            XTIRType* st = i.operands[0].kind == XTIROperandKindUse ? [self typeOf:i.operands[0].valueId] : rt;
            uint32_t a = [self value:i.operands[0] type:st];
            // A bool's byte as an integer: SPIR-V's OpTypeBool has no bits to
            // reinterpret (OpBitcast of one is invalid, and RADV's compiler
            // crashed on it), so it is 1 or 0 by OpSelect. As the port.
            if (a && st.kind == XTIRTypeKindBool && rt.kind != XTIRTypeKindBool && [self spvType:rt])
                {
                uint32_t one = [self value:[XTIROperand immIWithType:rt value:1] type:rt];
                uint32_t zero = [self value:[XTIROperand immIWithType:rt value:0] type:rt];
                if (!one || !zero)
                    return NO;
                [self setResult:i to:[self emit:SpvOpSelect type:[self spvType:rt] args:@[ @(a), @(one), @(zero) ]]];
                return YES;
                }
            // And an integer's byte as a bool: not zero.
            if (a && rt.kind == XTIRTypeKindBool && st.kind != XTIRTypeKindBool && [self spvType:st])
                {
                uint32_t zero = [self value:[XTIROperand immIWithType:st value:0] type:st];
                if (!zero)
                    return NO;
                [self setResult:i to:[self emit:SpvOpINotEqual type:[self.spv typeBool] args:@[ @(a), @(zero) ]]];
                return YES;
                }
            if (!a || st.byteWidth != rt.byteWidth || ![self spvType:rt])
                return NO;
            // A narrow result is re-wrapped to its own form: (u8) of a negative
            // i8 keeps only the low byte (both live sign- or zero-extended in 32).
            [self setResult:i to:[self spvCanon:[self emit:SpvOpBitcast type:[self spvType:rt] args:@[ @(a) ]] type:rt]];
            return YES;
            }
        case XTIROpLoad:
            {
            // An array reduction's array: a storage buffer of its own (#143).
            NSNumber* arr = self.helperMode ? nil : self.arrOf[@(i.result.valueId)];
            if (arr)
                {
                NSNumber* av = self.bufVar[spvArrKey(arr.unsignedIntegerValue)];
                if (!av)
                    return NO;
                XTSpvRecipe* r = [XTSpvRecipe new];
                r.base = av.unsignedIntValue;
                r.storage = SpvStorageStorageBuffer;
                r.members = @[ @([self.spv u32:0]) ];
                r.runArray = YES;
                r.pointee = rt.pointeeType;
                self.sf.recipeOf[@(i.result.valueId)] = r;
                return YES;
                }
            NSNumber* buf = self.bufferOf[@(i.result.valueId)];
            if (buf)
                {
                // The captured array itself: its buffer.
                XTSpvRecipe* r = [XTSpvRecipe new];
                r.base = [self.bufVar[buf] unsignedIntValue];
                r.storage = SpvStorageStorageBuffer;
                r.members = @[ @([self.spv u32:0]) ];
                r.runArray = YES;
                r.pointee = rt.pointeeType;
                r.words = [self.wordBufs containsObject:@(r.base)];
                r.bytes = [self.byteBufs containsObject:@(r.base)];
                self.sf.recipeOf[@(i.result.valueId)] = r;
                return YES;
                }
            if (rt.kind == XTIRTypeKindPtr)
                return NO;
            if ([self.sinitOf[@(i.operands[0].valueId)] boolValue])
                {
                [self setResult:i to:[self value:[XTIROperand immIWithType:rt value:2] type:rt]];
                return YES;
                }
            XTSpvRecipe* r = self.sf.recipeOf[@(i.operands[0].valueId)];
            uint32_t ty = [self spvType:[self spvValType:i.result.valueId type:rt]];
            if (!r || !ty || [self spvType:r.pointee] != ty)
                return NO;
            if (r.bytes)
                {
                uint32_t bv = [self byteLoad:r];
                if (!bv)
                    return NO;
                [self setResult:i to:bv];
                return YES;
                }
            if (r.words || r.wordShift)
                {
                uint32_t v = [self narrowLoad:r];
                if (!v)
                    return NO;
                [self setResult:i to:v];
                return YES;
                }
            uint32_t p = [self address:r];
            if (!p)
                return NO;
            [self setResult:i to:[self emit:SpvOpLoad type:ty args:@[ @(p) ]]];
            return YES;
            }
        case XTIROpStore:
            {
            if (i.operands[0].kind != XTIROperandKindUse)
                return NO;
            XTSpvRecipe* r = self.sf.recipeOf[@(i.operands[0].valueId)];
            if (!r)
                return NO;
            uint32_t v = [self boolAsInt:i.operands[1] recipe:r value:[self value:i.operands[1] type:r.pointee]];
            if (r.wordShift)
                return v && [self fieldStore:r value:v];
            if (r.bytes)
                return v && [self byteStore:r value:v];
            if (r.words)
                return v && [self narrowStore:r value:v];
            uint32_t p = [self address:r];
            if (!v || !p)
                return NO;
            [self emit:SpvOpStore words:@[ @(p), @(v) ]];
            return YES;
            }
        case XTIROpCall:
            return [self spvCall:i];
        case XTIROpAddrOf:
            {
            if (self.sinitOf[@(i.result.valueId)])
                return YES;
            if (self.dzSites[@(i.result.valueId)])
                return YES;
            // A work item's own array: a Function variable of an array type,
            // an element a slot of its SPIR-V type (a narrow one in 32 bits).
            NSNumber* loc = self.localOf[@(i.result.valueId)];
            if (loc)
                {
                XTIRType* et = self.localElem[loc];
                uint32_t ety = [self spvType:et];
                if (!ety || !et.byteWidth)
                    return NO;
                if (!self.sf.locals)
                    self.sf.locals = [NSMutableDictionary dictionary];
                NSNumber* var = self.sf.locals[loc];
                if (!var)
                    {
                    uint32_t n = (uint32_t)(self.localBytes[loc].unsignedIntegerValue / et.byteWidth);
                    uint32_t arrT = [self.spv cached:[NSString stringWithFormat:@"farr%u_%u", ety, n] op:SpvOpTypeArray
                                               words:@[ @(ety), @([self.spv u32:n]) ] resultFirst:YES];
                    uint32_t v = [self.spv newId];
                    spvOp(self.sf.vars, SpvOpVariable, @[ @([self.spv pointer:SpvStorageFunction to:arrT]), @(v),
                                                          @(SpvStorageFunction) ]);
                    var = @(v);
                    self.sf.locals[loc] = var;
                    }
                XTSpvRecipe* r = [XTSpvRecipe new];
                r.base = var.unsignedIntValue;
                r.storage = SpvStorageFunction;
                r.members = @[];
                r.pointee = rt.pointeeType;
                r.local = YES;
                self.sf.recipeOf[@(i.result.valueId)] = r;
                return YES;
                }
            NSString* tn = self.tableOf[@(i.result.valueId)];
            if (tn)
                {
                NSNumber* tv = self.spvTableVar[tn];
                uint32_t var = 0;
                if (tv)
                    var = tv.unsignedIntValue;
                else
                    {
                    var = [self spvDeclareTable:tn];
                    if (!var)
                        return NO;
                    self.spvTableVar[tn] = @(var);
                    }
                XTSpvRecipe* r = [XTSpvRecipe new];
                r.base = var;
                r.storage = self.spvTableComp[tn] ? SpvStorageWorkgroup : SpvStoragePrivate;
                r.members = @[];
                r.pointee = rt.pointeeType;
                r.local = YES;
                self.sf.recipeOf[@(i.result.valueId)] = r;
                return YES;
                }
            NSString* g = self.globalOf[@(i.result.valueId)];
            if (!g)
                return NO;
            XTSpvRecipe* r = [XTSpvRecipe new];
            r.base = [self.bufVar[@(-1 - (NSInteger)[self.globals indexOfObject:g])] unsignedIntValue];
            r.storage = SpvStorageStorageBuffer;
            r.members = @[ @([self.spv u32:0]) ];
            r.runArray = YES;
            r.pointee = rt.pointeeType;
            r.words = [self.wordBufs containsObject:@(r.base)];
            r.bytes = [self.byteBufs containsObject:@(r.base)];
            self.sf.recipeOf[@(i.result.valueId)] = r;
            return YES;
            }
        case XTIROpDbgValue:
            return YES;
        default:
            return NO;
        }
    }

// ── control flow: the dispatch loop ─────────────────────────────────────────

// The phi copies for the edge from -> target (each incoming value read
// before any is written, as a parallel copy), then pc; each store is
// conditional on `cond` (an id, or 0 for always): `pick` is the value stored
// when cond holds, the variable's old value otherwise. Straight-line code, so
// a conditional branch needs no construct of its own inside the switch.
- (BOOL)spvEdgeFrom:(XTIRBlock*)from to:(XTIRBlock*)target cond:(uint32_t)cond whenTrue:(BOOL)whenTrue
                vals:(NSMutableArray<NSNumber*>*)vals dsts:(NSMutableArray<NSNumber*>*)dsts
    {
    for (XTIRInsn* phi in target.phiNodes)
        {
        if (!phi.result || phi.result.type.kind == XTIRTypeKindMemory)
            continue;
        if (phi.result.type.kind == XTIRTypeKindPtr)
            return NO;   // a phi of pointers: not in this cut
        // A phi nothing reads has no variable (spvLocals): nothing to copy.
        if (!self.sf.varOf[@(phi.result.valueId)])
            continue;
        XTIROperand* in = nil;
        for (NSUInteger k = 0; k + 1 < phi.operands.count; k += 2)
            if (phi.operands[k].blockRef == from)
                in = phi.operands[k + 1];
        if (!in)
            return NO;
        uint32_t v = [self value:in type:phi.result.type];
        if (!v)
            return NO;
        // A bool incoming at a phi of bytes (a `(u8)` of a comparison is
        // dropped, a Bool being a byte) is 1 or 0; a byte at a bool phi, not
        // zero. As the port.
        XTIRType* it = in.kind == XTIROperandKindUse ? [self typeOf:in.valueId] : nil;
        if (it && (it.kind == XTIRTypeKindBool) != (phi.result.type.kind == XTIRTypeKindBool))
            {
            XTIRType* zt = it.kind == XTIRTypeKindBool ? phi.result.type : it;
            uint32_t zero = [self value:[XTIROperand immIWithType:zt value:0] type:zt];
            if (!zero)
                return NO;
            if (it.kind == XTIRTypeKindBool)
                {
                uint32_t one = [self value:[XTIROperand immIWithType:zt value:1] type:zt];
                if (!one)
                    return NO;
                v = [self emit:SpvOpSelect type:[self spvType:zt] args:@[ @(v), @(one), @(zero) ]];
                }
            else
                v = [self emit:SpvOpINotEqual type:[self.spv typeBool] args:@[ @(v), @(zero) ]];
            }
        NSNumber* dst = self.sf.varOf[@(phi.result.valueId)];
        if (cond)
            {
            uint32_t ty = [self spvType:phi.result.type];
            uint32_t old = [self emit:SpvOpLoad type:ty args:@[ dst ]];
            v = [self emit:SpvOpSelect type:ty args:whenTrue ? @[ @(cond), @(v), @(old) ] : @[ @(cond), @(old), @(v) ]];
            }
        [vals addObject:@(v)];
        [dsts addObject:dst];
        }
    return YES;
    }

- (void)spvStores:(NSArray<NSNumber*>*)vals dsts:(NSArray<NSNumber*>*)dsts
    {
    for (NSUInteger k = 0; k < vals.count; k++)
        [self emit:SpvOpStore words:@[ dsts[k], vals[k] ]];
    }

- (uint32_t)spvBlockNumber:(XTIRBlock*)b
    {
    return [self.spv u32:[self.blockIndex[b.name] unsignedIntValue]];
    }

// The function's blocks as the dispatch loop, from its entry label onwards
// (the caller has placed the entry label and anything before the loop).
// `exitLabel` is where the loop's merge goes on.
- (BOOL)spvDispatchMerge:(uint32_t)mergeLabel guard:(uint32_t)guard
    {
    XTSpvFunc* f = self.sf;
    uint32_t head = [self label], test = [self label], body = [self label], cont = [self label],
             dflt = [self label];
    f.loopContinue = cont;
    [self emit:SpvOpBranch words:@[ @(head) ]];
    [self place:head];
    [self emit:SpvOpLoopMerge words:@[ @(mergeLabel), @(cont), @0 ]];
    [self emit:SpvOpBranch words:@[ @(test) ]];
    [self place:test];
    uint32_t pc = [self emit:SpvOpLoad type:[self.spv typeInt:32] args:@[ @(f.pcVar) ]];
    uint32_t go = [self emit:SpvOpINotEqual type:[self.spv typeBool] args:@[ @(pc), @([self.spv u32:kExit]) ]];
    if (guard)
        go = [self emit:SpvOpLogicalAnd type:[self.spv typeBool] args:@[ @(go), @(guard) ]];
    [self emit:SpvOpBranchConditional words:@[ @(go), @(body), @(mergeLabel) ]];
    [self place:body];
    NSMutableArray<NSNumber*>* caseLabels = [NSMutableArray array];
    NSMutableArray* sw = [NSMutableArray arrayWithObjects:@(pc), @(dflt), nil];
    for (NSUInteger k = 0; k < self.fn.blocks.count; k++)
        {
        uint32_t l = [self label];
        [caseLabels addObject:@(l)];
        [sw addObject:@((uint32_t)k)];
        [sw addObject:@(l)];
        }
    uint32_t swMerge = [self label];
    [self emit:SpvOpSelectionMerge words:@[ @(swMerge), @0 ]];
    [self emit:SpvOpSwitch words:sw];
    for (NSUInteger k = 0; k < self.fn.blocks.count; k++)
        {
        XTIRBlock* b = self.fn.blocks[k];
        [self place:caseLabels[k].unsignedIntValue];
        for (XTIRInsn* i in b.instructions)
            if (![self spvStatement:i])
                {
                [self because:[self whyFor:i ptx:YES]];
                return NO;
                }
        XTIRInsn* t = b.terminator;
        NSMutableArray<NSNumber*>* vals = [NSMutableArray array];
        NSMutableArray<NSNumber*>* dsts = [NSMutableArray array];
        switch (t.opcode)
            {
            case XTIROpBranch:
                if (![self spvEdgeFrom:b to:t.operands[0].blockRef cond:0 whenTrue:YES vals:vals dsts:dsts])
                    return NO;
                [self spvStores:vals dsts:dsts];
                [self emit:SpvOpStore words:@[ @(f.pcVar), @([self spvBlockNumber:t.operands[0].blockRef]) ]];
                break;
            case XTIROpCondBranch:
                {
                uint32_t c = [self value:t.operands[0] type:nil];
                if (!c)
                    return NO;
                XTIRBlock* yes = t.operands[1].blockRef;
                XTIRBlock* no = t.operands[2].blockRef;
                if (yes == no)
                    {
                    if (![self spvEdgeFrom:b to:yes cond:0 whenTrue:YES vals:vals dsts:dsts])
                        return NO;
                    }
                else if (![self spvEdgeFrom:b to:yes cond:c whenTrue:YES vals:vals dsts:dsts] ||
                         ![self spvEdgeFrom:b to:no cond:c whenTrue:NO vals:vals dsts:dsts])
                    return NO;
                [self spvStores:vals dsts:dsts];
                uint32_t next = [self emit:SpvOpSelect type:[self.spv typeInt:32]
                                      args:@[ @(c), @([self spvBlockNumber:yes]), @([self spvBlockNumber:no]) ]];
                [self emit:SpvOpStore words:@[ @(f.pcVar), @(next) ]];
                break;
                }
            case XTIROpReturn:
                {
                XTIROperand* rv = t.operands.count ? t.operands[0] : nil;
                XTIRType* rvt = !rv ? nil : rv.kind == XTIROperandKindUse ? [self typeOf:rv.valueId] : self.fn.returnType;
                if (self.helperMode && rvt && rvt.kind != XTIRTypeKindMemory)
                    {
                    uint32_t v = [self value:rv type:rvt];
                    if (!v || !f.retVar)
                        return NO;
                    [self emit:SpvOpStore words:@[ @(f.retVar), @(v) ]];
                    }
                [self emit:SpvOpStore words:@[ @(f.pcVar), @([self.spv u32:kExit]) ]];
                break;
                }
            // After a divide by zero has raised the flag: this work item stops,
            // as at its end, so the barriers and the reduction still run.
            case XTIROpUnreachable:
                if (!self.usesDz || self.helperMode)
                    return NO;
                [self emit:SpvOpStore words:@[ @(f.pcVar), @([self.spv u32:kExit]) ]];
                break;
            default:
                return NO;
            }
        [self emit:SpvOpBranch words:@[ @(swMerge) ]];
        }
    [self place:dflt];
    [self emit:SpvOpStore words:@[ @(f.pcVar), @([self.spv u32:kExit]) ]];
    [self emit:SpvOpBranch words:@[ @(swMerge) ]];
    [self place:swMerge];
    [self emit:SpvOpBranch words:@[ @(cont) ]];
    [self place:cont];
    [self emit:SpvOpBranch words:@[ @(head) ]];
    [self place:mergeLabel];
    return YES;
    }

// ── structured control flow ─────────────────────────────────────────────────
// The Metal printer's plan (planStructure) as SPIR-V constructs: a loop is a
// header with OpLoopMerge, its exit the merge and a continue target that
// branches back; an if is an OpSelectionMerge at its join. A SIMD group's
// threads then reconverge after each, which the dispatch loop never lets
// them do. Values stay in Function variables and phis stay copies on their
// edges, as in the dispatch loop. The walk runs dry first, to learn whether
// the shape fits, and only then emits; a shape that does not keeps the
// dispatch loop. The body sits in a loop that runs once, so the kernel's
// return is a break from anywhere outside its own loops.

- (void)spvBranch:(uint32_t)to
    {
    XTSpvFunc* f = self.sf;
    if (!f.dry)
        [self emit:SpvOpBranch words:@[ @(to) ]];
    f.open = NO;
    }

- (BOOL)spvJumpFrom:(NSUInteger)u to:(NSUInteger)v loop:(NSInteger)h exit:(NSInteger)e follow:(NSInteger)fo
    {
    XTSpvFunc* f = self.sf;
    if (!f.dry)
        {
        NSMutableArray<NSNumber*>* vals = [NSMutableArray array];
        NSMutableArray<NSNumber*>* dsts = [NSMutableArray array];
        if (![self spvEdgeFrom:self.fn.blocks[u] to:self.fn.blocks[v] cond:0 whenTrue:YES vals:vals dsts:dsts])
            return NO;
        [self spvStores:vals dsts:dsts];
        }
    if ((NSInteger)v == h)
        {
        [self spvBranch:f.loopCont[@(h)].unsignedIntValue];
        return YES;
        }
    if ((NSInteger)v == e)
        {
        [self spvBranch:f.loopMerge[@(h)].unsignedIntValue];
        return YES;
        }
    if ((NSInteger)v == fo)
        return YES;
    if (self.loopOf[@(v)])
        return [self spvStructuredLoop:v exit:e follow:fo outerLoop:h];
    if ([self.fwdPreds[v] unsignedIntegerValue] != 1)
        return NO;
    return [self spvStructuredBlock:v loop:h exit:e follow:fo];
    }

- (BOOL)spvStructuredLoop:(NSUInteger)x exit:(NSInteger)oe follow:(NSInteger)of outerLoop:(NSInteger)oh
    {
    XTSpvFunc* f = self.sf;
    if ([self.fwdPreds[x] unsignedIntegerValue] != 1)
        return NO;
    NSUInteger ex = [self.loopExit[@(x)] unsignedIntegerValue];
    if (oh >= 0 && ![self.loopOf[@(oh)] containsIndex:ex] && (NSInteger)ex != oe && (NSInteger)ex != of)
        return NO;
    uint32_t head = 0, body = 0, cont = 0, merge = 0;
    if (!f.dry)
        {
        head = [self label], body = [self label], cont = [self label], merge = [self label];
        f.loopCont[@(x)] = @(cont);
        f.loopMerge[@(x)] = @(merge);
        [self emit:SpvOpBranch words:@[ @(head) ]];
        [self place:head];
        [self emit:SpvOpLoopMerge words:@[ @(merge), @(cont), @0 ]];
        [self emit:SpvOpBranch words:@[ @(body) ]];
        [self place:body];
        }
    f.open = YES;
    if (![self spvStructuredBlock:x loop:(NSInteger)x exit:(NSInteger)ex follow:-1])
        return NO;
    if (f.open)
        [self spvBranch:cont];
    if (!f.dry)
        {
        [self place:cont];
        [self emit:SpvOpBranch words:@[ @(head) ]];
        [self place:merge];
        }
    f.open = YES;
    if ((NSInteger)ex == of)
        return YES;
    if ((NSInteger)ex == oh)
        {
        [self spvBranch:f.loopCont[@(oh)].unsignedIntValue];
        return YES;
        }
    if ((NSInteger)ex == oe)
        {
        [self spvBranch:f.loopMerge[@(oh)].unsignedIntValue];
        return YES;
        }
    if (self.loopOf[@(ex)])
        return NO;
    return [self spvStructuredBlock:ex loop:oh exit:oe follow:of];
    }

- (BOOL)spvStructuredBlock:(NSUInteger)x loop:(NSInteger)h exit:(NSInteger)e follow:(NSInteger)fo
    {
    XTSpvFunc* f = self.sf;
    XTIRBlock* b = self.fn.blocks[x];
    if (!f.dry)
        for (XTIRInsn* i in b.instructions)
            if (![self spvStatement:i])
                {
                [self because:[self whyFor:i ptx:YES]];
                return NO;
                }
    XTIRInsn* t = b.terminator;
    if (t.opcode == XTIROpReturn)
        {
        if (self.helperMode)
            {
            // A function's return may stand anywhere in structured SPIR-V.
            XTIROperand* rv = t.operands.count ? t.operands[0] : nil;
            XTIRType* rvt = !rv ? nil : rv.kind == XTIROperandKindUse ? [self typeOf:rv.valueId] : self.fn.returnType;
            if (!f.dry)
                {
                if (rvt && rvt.kind != XTIRTypeKindMemory)
                    {
                    uint32_t v = [self value:rv type:rvt];
                    if (!v)
                        return NO;
                    [self emit:SpvOpReturnValue words:@[ @(v) ]];
                    }
                else
                    [self emit:SpvOpReturn words:@[]];
                }
            f.open = NO;
            return YES;
            }
        // The kernel's work ends: a break from the loop that runs once,
        // which only works from outside any loop of the kernel's own.
        if (h >= 0)
            return NO;
        [self spvBranch:f.exitLabel];
        return YES;
        }
    if (t.opcode == XTIROpBranch)
        return [self spvJumpFrom:x to:[self indexOf:t.operands[0].blockRef] loop:h exit:e follow:fo];
    if (t.opcode != XTIROpCondBranch)
        return NO;
    // CondBranch: a selection that merges at x's immediate post-dominator.
    NSUInteger n = self.fn.blocks.count;
    NSInteger j = [self.ipdom[x] integerValue];
    if (j < 0)
        return NO;
    NSInteger join = (j == (NSInteger)n) ? fo : j;
    if (join >= 0 && join != h && join != e && join != fo)
        if (h >= 0 && ![self.loopOf[@(h)] containsIndex:(NSUInteger)join])
            return NO;
    uint32_t yes = 0, no = 0, merge = 0;
    if (!f.dry)
        {
        uint32_t c = [self value:t.operands[0] type:nil];
        if (!c)
            return NO;
        yes = [self label], no = [self label], merge = [self label];
        [self emit:SpvOpSelectionMerge words:@[ @(merge), @0 ]];
        [self emit:SpvOpBranchConditional words:@[ @(c), @(yes), @(no) ]];
        [self place:yes];
        }
    f.open = YES;
    if (![self spvJumpFrom:x to:[self indexOf:t.operands[1].blockRef] loop:h exit:e follow:join])
        return NO;
    if (f.open)
        [self spvBranch:merge];
    if (!f.dry)
        [self place:no];
    f.open = YES;
    if (![self spvJumpFrom:x to:[self indexOf:t.operands[2].blockRef] loop:h exit:e follow:join])
        return NO;
    if (f.open)
        [self spvBranch:merge];
    if (!f.dry)
        [self place:merge];
    f.open = YES;
    if (join < 0)
        {
        // Both ways left by a branch: the merge is never reached.
        if (!f.dry)
            [self emit:SpvOpUnreachable words:@[]];
        f.open = NO;
        return YES;
        }
    if (join == fo)
        return YES;
    if (join == h)
        {
        [self spvBranch:f.loopCont[@(h)].unsignedIntValue];
        return YES;
        }
    if (join == e)
        {
        [self spvBranch:f.loopMerge[@(h)].unsignedIntValue];
        return YES;
        }
    if (self.loopOf[@(join)])
        return [self spvStructuredLoop:(NSUInteger)join exit:e follow:fo outerLoop:h];
    return [self spvStructuredBlock:(NSUInteger)join loop:h exit:e follow:fo];
    }

// The walk from the entry block, dry or emitting.
- (BOOL)spvStructuredWalk
    {
    self.sf.open = YES;
    return self.loopOf[@0] ? [self spvStructuredLoop:0 exit:-1 follow:-1 outerLoop:-1]
                           : [self spvStructuredBlock:0 loop:-1 exit:-1 follow:-1];
    }

// The function's blocks, structured where their shape allows, else as the
// dispatch loop; then `mergeLabel` is placed. A guard, if any, must hold for
// the body to run at all.
- (BOOL)spvBodyMerge:(uint32_t)mergeLabel guard:(uint32_t)guard
    {
    XTSpvFunc* f = self.sf;
    f.dry = YES;
    BOOL fits = [self planStructure] && [self spvStructuredWalk];
    f.dry = NO;
    if (!fits)
        return [self spvDispatchMerge:mergeLabel guard:guard];
    f.loopCont = [NSMutableDictionary dictionary];
    f.loopMerge = [NSMutableDictionary dictionary];
    f.exitLabel = mergeLabel;
    uint32_t head = [self label], body = [self label], cont = [self label];
    [self emit:SpvOpBranch words:@[ @(head) ]];
    [self place:head];
    [self emit:SpvOpLoopMerge words:@[ @(mergeLabel), @(cont), @0 ]];
    if (guard)
        [self emit:SpvOpBranchConditional words:@[ @(guard), @(body), @(mergeLabel) ]];
    else
        [self emit:SpvOpBranch words:@[ @(body) ]];
    [self place:body];
    if (![self spvStructuredWalk])
        return NO;
    if (f.open)
        [self emit:SpvOpBranch words:@[ @(mergeLabel) ]];
    [self place:cont];
    [self emit:SpvOpBranch words:@[ @(head) ]];
    [self place:mergeLabel];
    return YES;
    }

// A variable for every SSA value that is read and is not a pointer or the
// memory token; a type this cut cannot hold fails. A value nothing reads (a
// narrowing pass's leftover constant, say) gets none and is not printed.
- (BOOL)spvDeclareValues
    {
    NSMutableSet<NSNumber*>* used = [NSMutableSet set];
    for (XTIRBlock* b in self.fn.blocks)
        {
        NSMutableArray<XTIRInsn*>* all = [NSMutableArray arrayWithArray:b.phiNodes];
        [all addObjectsFromArray:b.instructions];
        if (b.terminator)
            [all addObject:b.terminator];
        for (XTIRInsn* i in all)
            for (XTIROperand* o in i.operands)
                if (o.kind == XTIROperandKindUse)
                    [used addObject:@(o.valueId)];
        }
    self.sf.used = used;
    for (XTIRBlock* b in self.fn.blocks)
        {
        NSMutableArray<XTIRInsn*>* all = [NSMutableArray arrayWithArray:b.phiNodes];
        [all addObjectsFromArray:b.instructions];
        for (XTIRInsn* i in all)
            {
            if (!i.result)
                continue;
            XTIRType* t = [self spvValType:i.result.valueId type:i.result.type];
            if (t.kind == XTIRTypeKindMemory || t.kind == XTIRTypeKindPtr || ![used containsObject:@(i.result.valueId)])
                continue;
            uint32_t ty = [self spvType:t];
            if (!ty)
                {
                [self because:@"it uses a value its Vulkan version cannot hold yet"];
                return NO;
                }
            self.sf.varOf[@(i.result.valueId)] = @([self localVar:ty]);
            }
        }
    return YES;
    }

- (XTSpvFunc*)spvNewFunc
    {
    XTSpvFunc* f = [XTSpvFunc new];
    f.vars = [NSMutableArray array];
    f.code = [NSMutableArray array];
    f.varOf = [NSMutableDictionary dictionary];
    f.recipeOf = [NSMutableDictionary dictionary];
    return f;
    }

// Ends a function: its variables at the head of the entry block (after the
// entry label, which is the code's first instruction).
- (void)spvFinish:(XTSpvFunc*)f into:(NSMutableArray<NSNumber*>*)out
    {
    // code[0..1] is OpLabel entry.
    [out addObjectsFromArray:[f.code subarrayWithRange:NSMakeRange(0, 2)]];
    [out addObjectsFromArray:f.vars];
    [out addObjectsFromArray:[f.code subarrayWithRange:NSMakeRange(2, f.code.count - 2)]];
    }

// A read-only table's variable: an array of its SPIR-V element type, filled
// from the symbol's static initialiser by a constant composite the first
// invocation copies in (Workgroup storage while the budget holds it, else a
// Private variable with that initialiser). Returns the variable's id, or 0.
- (uint32_t)spvDeclareTable:(NSString*)name
    {
    XTIRLayout* l = nil;
    XTIRSymbol* g = [self tableSymbolNamed:name layout:&l];
    if (!g || !l || !l.isArray || !parTableElem(l.elementType))
        return 0;
    XTIRType* et = l.elementType;
    uint32_t ety = [self spvType:et];
    if (!ety || l.elementCount64 > 0xffffffffull)
        return 0;
    uint32_t n = (uint32_t)l.elementCount64;
    XTSpvModule* m = self.spv;
    uint32_t arrT = [m cached:[NSString stringWithFormat:@"tblarr%u_%u", ety, n] op:SpvOpTypeArray
                         words:@[ @(ety), @([m u32:n]) ] resultFirst:YES];
    uint32_t ew = et.byteWidth;
    BOOL wide = ew == 8;
    NSMutableArray<NSNumber*>* words = [NSMutableArray arrayWithObjects:@(arrT), @0, nil];
    for (uint64_t k = 0; k < l.elementCount64; k++)
        {
        uint64_t raw = parTableBits(g, k, ew);
        uint64_t bits = raw;
        switch (et.kind)
            {
            case XTIRTypeKindI8: bits = (uint64_t)(int64_t)(int8_t)raw; break;
            case XTIRTypeKindI16: bits = (uint64_t)(int64_t)(int16_t)raw; break;
            case XTIRTypeKindU8: bits = raw & 0xff; break;
            case XTIRTypeKindU16: bits = raw & 0xffff; break;
            case XTIRTypeKindI32: case XTIRTypeKindU32: case XTIRTypeKindF32: bits = (uint32_t)raw; break;
            case XTIRTypeKindI64: case XTIRTypeKindU64: break;
            default: return 0;
            }
        uint32_t c = [m constant:ety bits:bits wide:wide];
        [words addObject:@(c)];
        }
    uint32_t comp = [m newId];
    words[1] = @(comp);
    spvOp(m.globals, SpvOpConstantComposite, words);
    uint32_t var = [m newId];
    // Workgroup storage where the kernel's workgroup budget holds the table:
    // the workgroup's first invocation writes the constant array into the one
    // copy shared by its threads (spvPrint's init). Private storage would be
    // a copy in every invocation (#2161): measured 10x slower at 256 entries
    // on NVIDIA Vulkan and 4x on WebGPU.
    uint64_t bytes = l.elementCount64 * ew;
    uint64_t have = [self.spvTblWg[@"used"] unsignedLongLongValue];
    uint64_t budget = [self.spvTblWg[@"budget"] unsignedLongLongValue];
    if (have + bytes <= budget)
        {
        spvOp(m.globals, SpvOpVariable, @[ @([m pointer:SpvStorageWorkgroup to:arrT]), @(var),
                                           @(SpvStorageWorkgroup) ]);
        self.spvTblWg[@"used"] = @(have + bytes);
        if (!self.spvTableComp)
            self.spvTableComp = [NSMutableDictionary dictionary];
        self.spvTableComp[name] = @(comp);
        }
    else
        spvOp(m.globals, SpvOpVariable, @[ @([m pointer:SpvStoragePrivate to:arrT]), @(var),
                                           @(SpvStoragePrivate), @(comp) ]);
    return var;
    }

// ── a helper ────────────────────────────────────────────────────────────────

// This (helper-mode) printer's function as a SPIR-V function of scalars: its id, or 0.
- (uint32_t)spvHelper
    {
    self.def = [NSMutableDictionary dictionary];
    self.space = [NSMutableDictionary dictionary];
    self.bufferOf = [NSMutableDictionary dictionary];
    self.bufferFields = [NSMutableIndexSet indexSet];
    self.reductionFields = [NSMutableIndexSet indexSet];
    self.blockIndex = [NSMutableDictionary dictionary];
    if (!self.globals)
        self.globals = [NSMutableArray array];
    self.globalOf = [NSMutableDictionary dictionary];
    if (![self analyse])
        return 0;
    NSUInteger bi = 0;
    for (XTIRBlock* b in self.fn.blocks)
        self.blockIndex[b.name] = @(bi++);
    XTIRType* rt = self.fn.returnType;
    BOOL isVoid = !rt || rt.kind == XTIRTypeKindVoid || rt.kind == XTIRTypeKindMemory;
    uint32_t ret = isVoid ? [self.spv typeVoid] : [self spvType:rt];
    if (!ret)
        return 0;
    NSMutableArray* fnTypeWords = [NSMutableArray arrayWithObject:@(ret)];
    NSMutableArray<NSNumber*>* paramTys = [NSMutableArray array];
    for (NSUInteger k = 0; k + 1 < self.fn.paramTypes.count; k++)
        {
        uint32_t t = [self spvType:self.fn.paramTypes[k]];
        if (!t)
            return 0;
        [paramTys addObject:@(t)];
        [fnTypeWords addObject:@(t)];
        }
    NSString* key = [NSString stringWithFormat:@"fn%@", [fnTypeWords componentsJoinedByString:@"_"]];
    uint32_t fnType = [self.spv cached:key op:SpvOpTypeFunction words:fnTypeWords resultFirst:YES];
    uint32_t fid = [self.spv newId];
    self.sf = [self spvNewFunc];
    NSMutableArray<NSNumber*>* header = [NSMutableArray array];
    spvOp(header, SpvOpFunction, @[ @(ret), @(fid), @0, @(fnType) ]);
    NSMutableArray<NSNumber*>* params = [NSMutableArray array];
    for (NSUInteger k = 0; k < paramTys.count; k++)
        {
        uint32_t p = [self.spv newId];
        spvOp(header, SpvOpFunctionParameter, @[ paramTys[k], @(p) ]);
        [params addObject:@(p)];
        }
    [self place:[self label]];
    // Parameter n is value n: each gets a variable, stored on entry.
    for (NSUInteger k = 0; k < params.count; k++)
        {
        uint32_t v = [self localVar:paramTys[k].unsignedIntValue];
        self.sf.varOf[@(k)] = @(v);
        [self emit:SpvOpStore words:@[ @(v), params[k] ]];
        }
    if (![self spvDeclareValues])
        return 0;
    self.sf.pcVar = [self localVar:[self.spv typeInt:32]];
    [self emit:SpvOpStore words:@[ @(self.sf.pcVar), @([self.spv u32:0]) ]];
    if (!isVoid)
        self.sf.retVar = [self localVar:ret];
    uint32_t merge = [self label];
    if (![self spvBodyMerge:merge guard:0])
        return 0;
    if (isVoid)
        [self emit:SpvOpReturn words:@[]];
    else
        [self emit:SpvOpReturnValue words:@[ @([self emit:SpvOpLoad type:ret args:@[ @(self.sf.retVar) ]]) ]];
    [self emit:SpvOpFunctionEnd words:@[]];
    [self.spv.funcs addObjectsFromArray:header];
    [self spvFinish:self.sf into:self.spv.funcs];
    return fid;
    }

// ── the kernel ──────────────────────────────────────────────────────────────

// A storage buffer of `elem` (runtime array, stride `stride`) at `binding`:
// its variable.
- (uint32_t)spvBuffer:(uint32_t)elem stride:(uint32_t)stride binding:(uint32_t)binding readOnly:(BOOL)ro
    {
    XTSpvModule* m = self.spv;
    uint32_t arr = [m newId];
    spvOp(m.globals, SpvOpTypeRuntimeArray, @[ @(arr), @(elem) ]);
    spvOp(m.decos, SpvOpDecorate, @[ @(arr), @(SpvDecArrayStride), @(stride) ]);
    uint32_t st = [m newId];
    spvOp(m.globals, SpvOpTypeStruct, @[ @(st), @(arr) ]);
    spvOp(m.decos, SpvOpDecorate, @[ @(st), @(SpvDecBlock) ]);
    spvOp(m.decos, SpvOpMemberDecorate, @[ @(st), @0, @(SpvDecOffset), @0 ]);
    if (ro)
        spvOp(m.decos, SpvOpMemberDecorate, @[ @(st), @0, @(SpvDecNonWritable) ]);
    uint32_t v = [m newId];
    spvOp(m.globals, SpvOpVariable, @[ @([m pointer:SpvStorageStorageBuffer to:st]), @(v), @(SpvStorageStorageBuffer) ]);
    spvOp(m.decos, SpvOpDecorate, @[ @(v), @(SpvDecDescriptorSet), @0 ]);
    spvOp(m.decos, SpvOpDecorate, @[ @(v), @(SpvDecBinding), @(binding) ]);
    return v;
    }

// In the 32-bit span form, the loads of lo or hi (fields 1 and 2) whose every
// use truncates to 32 bits or less: those, and only those, are u32. A loop
// over a 32-bit variable reads its bounds that way. As the port.
- (NSMutableSet<NSNumber*>*)spvNarrowLoHi
    {
    NSMutableSet<NSNumber*>* addrs = [NSMutableSet set];
    NSMutableSet<NSNumber*>* loads = [NSMutableSet set];
    for (int pass = 0; pass < 3; pass++)
        for (XTIRBlock* b in self.fn.blocks)
            {
            NSMutableArray<XTIRInsn*>* all = [NSMutableArray arrayWithArray:b.phiNodes];
            [all addObjectsFromArray:b.instructions];
            if (b.terminator)
                [all addObject:b.terminator];
            for (XTIRInsn* i in all)
                {
                if (pass == 0)
                    {
                    if (i.opcode == XTIROpFieldAddr && i.result)
                        {
                        NSInteger k = [self selfFieldOf:[XTIROperand useWithValueId:i.result.valueId]];
                        if (k == 1 || k == 2)
                            [addrs addObject:@(i.result.valueId)];
                        }
                    continue;
                    }
                if (pass == 1)
                    {
                    if (i.opcode != XTIROpLoad || !i.result || !i.operands.count)
                        continue;
                    if (i.operands[0].kind == XTIROperandKindUse && [addrs containsObject:@(i.operands[0].valueId)])
                        [loads addObject:@(i.result.valueId)];
                    continue;
                    }
                // pass 2: a use other than a truncation to 32 bits or less widens it.
                XTIRTypeKind rk = i.result ? i.result.type.kind : XTIRTypeKindVoid;
                BOOL narrowing = i.opcode == XTIROpTrunc && i.result &&
                    (rk == XTIRTypeKindU32 || rk == XTIRTypeKindI32 || rk == XTIRTypeKindU16 ||
                     rk == XTIRTypeKindI16 || rk == XTIRTypeKindU8 || rk == XTIRTypeKindI8);
                for (XTIROperand* op in i.operands)
                    if (op.kind == XTIROperandKindUse && !narrowing)
                        [loads removeObject:@(op.valueId)];
                }
            }
    return loads;
    }

// The "full" form (V3D, 2026-10-30): a pipeline specialised with SpecId 0
// true runs only where every thread has exactly one item, and there the item
// loop's entry test (lo < hi) is true and its latch test (i + 1 < hi) false.
// Folding both lets the driver see the item's own loops as uniform (Mesa's
// V3D compiles a loop inside divergent control flow lane by lane). The
// compares against hi qualify only in that shape: the entry's left side is
// lo; the latch's is i + 1 for the induction variable i, a phi of lo and that
// sum. Anything else that uses hi, and the kernel has no full form: nil. As
// the port (spvFullCmps).
- (nullable NSDictionary<NSNumber*, NSString*>*)spvFullCmps
    {
    NSMutableDictionary<NSNumber*, NSString*>* addrK = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber*, NSString*>* loadK = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber*, NSString*>* truncK = [NSMutableDictionary dictionary];
    NSMutableSet<NSNumber*>* phiLo = [NSMutableSet set];
    NSMutableDictionary<NSNumber*, NSNumber*>* addOf = [NSMutableDictionary dictionary];
    NSMutableArray<XTIRInsn*>* insns = [NSMutableArray array];
    for (XTIRBlock* b in self.fn.blocks)
        {
        [insns addObjectsFromArray:b.phiNodes];
        [insns addObjectsFromArray:b.instructions];
        if (b.terminator)
            [insns addObject:b.terminator];
        }
    for (int pass = 0; pass < 5; pass++)
        for (XTIRInsn* i in insns)
            {
            XTIROperand* o0 = i.operands.count ? i.operands[0] : nil;
            BOOL u0 = o0 && o0.kind == XTIROperandKindUse;
            if (pass == 0 && i.opcode == XTIROpFieldAddr && i.result)
                {
                NSInteger k = [self selfFieldOf:[XTIROperand useWithValueId:i.result.valueId]];
                if (k == 1 || k == 2)
                    addrK[@(i.result.valueId)] = [NSString stringWithFormat:@"%ld", (long)k];
                }
            if (pass == 1 && i.opcode == XTIROpLoad && i.result && u0 && addrK[@(o0.valueId)] &&
                [self.narrowVals containsObject:@(i.result.valueId)])
                loadK[@(i.result.valueId)] = addrK[@(o0.valueId)];
            if (pass == 2 && i.opcode == XTIROpTrunc && i.result && u0 && loadK[@(o0.valueId)])
                truncK[@(i.result.valueId)] = loadK[@(o0.valueId)];
            if (pass == 3 && i.opcode == XTIROpPhi && i.result)
                for (XTIROperand* op in i.operands)
                    if (op.kind == XTIROperandKindUse && [truncK[@(op.valueId)] isEqualToString:@"1"])
                        [phiLo addObject:@(i.result.valueId)];
            if (pass == 4 && i.opcode == XTIROpAdd && i.result && u0 && i.operands.count == 2 &&
                [phiLo containsObject:@(o0.valueId)])
                {
                XTIROperand* o1 = i.operands[1];
                if (o1.kind == XTIROperandKindImmI && o1.intValue == 1)
                    addOf[@(i.result.valueId)] = @(o0.valueId);
                }
            }
    // The induction phi's incomings: lo, or its own sum, and nothing else.
    for (XTIRInsn* i in insns)
        {
        if (i.opcode != XTIROpPhi || !i.result || ![phiLo containsObject:@(i.result.valueId)])
            continue;
        for (XTIROperand* op in i.operands)
            {
            if (op.kind != XTIROperandKindUse)
                continue;
            BOOL ok = [truncK[@(op.valueId)] isEqualToString:@"1"] ||
                      [addOf[@(op.valueId)] isEqualToNumber:@(i.result.valueId)];
            if (!ok)
                [phiLo removeObject:@(i.result.valueId)];
            }
        }
    NSMutableDictionary<NSNumber*, NSString*>* out = [NSMutableDictionary dictionary];
    for (XTIRInsn* i in insns)
        for (NSUInteger k = 0; k < i.operands.count; k++)
            {
            XTIROperand* op = i.operands[k];
            if (op.kind != XTIROperandKindUse || ![truncK[@(op.valueId)] isEqualToString:@"2"])
                continue;
            // A use of hi: only as the right side of lo < hi or i + 1 < hi.
            if (i.opcode != XTIROpICmp || k != 1 || !i.result ||
                !(i.predicate == XTIRICmpULT || i.predicate == XTIRICmpSLT))
                return nil;
            XTIROperand* a = i.operands[0];
            if (a.kind != XTIROperandKindUse)
                return nil;
            if ([truncK[@(a.valueId)] isEqualToString:@"1"])
                out[@(i.result.valueId)] = @"h";
            else if (addOf[@(a.valueId)] && [phiLo containsObject:addOf[@(a.valueId)]])
                out[@(i.result.valueId)] = @"l";
            else
                return nil;
            }
    return out.count ? out : nil;
    }

- (nullable NSData*)spvPrint
    {
    self.def = [NSMutableDictionary dictionary];
    self.space = [NSMutableDictionary dictionary];
    self.bufferOf = [NSMutableDictionary dictionary];
    self.bufferFields = [NSMutableIndexSet indexSet];
    self.reductionFields = [NSMutableIndexSet indexSet];
    self.blockIndex = [NSMutableDictionary dictionary];
    XTIRType* selfT = self.fn.paramTypes.count ? self.fn.paramTypes[0] : nil;
    self.objLayout = selfT.kind == XTIRTypeKindPtr ? selfT.pointeeType.layout : nil;
    self.globals = [NSMutableArray array];
    self.globalOf = [NSMutableDictionary dictionary];
    self.tables = [NSMutableArray array];
    NSArray<XTIRLayoutField*>* fl = self.objLayout.fields;
    if (!self.objLayout || fl.count < 3 || fl[1].type.kind != XTIRTypeKindI64 || fl[2].type.kind != XTIRTypeKindI64)
        return nil;
    if (![self analyse])
        return nil;
    [self addLargeHelperTables];
    NSUInteger bi = 0;
    for (XTIRBlock* b in self.fn.blocks)
        self.blockIndex[b.name] = @(bi++);

    XTSpvModule* m = [XTSpvModule new];
    self.spv = m;
    self.spvHelpers = [NSMutableDictionary dictionary];
    self.spvTableVar = [NSMutableDictionary dictionary];
    self.bufVar = [NSMutableDictionary dictionary];
    self.memberOf = [NSMutableDictionary dictionary];
    self.narrowShiftOf = [NSMutableDictionary dictionary];
    self.wordBufs = [NSMutableSet set];
    self.byteBufs = [NSMutableSet set];
    self.narrowVals = self.span32 ? [self spvNarrowLoHi] : [NSMutableSet set];

    // The object's fields the kernel reads or writes (other than captured
    // arrays): lo, hi, and every `FieldAddr self, #k`, in field order.
    NSMutableIndexSet* used = [NSMutableIndexSet indexSetWithIndex:1];
    [used addIndex:2];
    for (XTIRBlock* b in self.fn.blocks)
        for (XTIRInsn* i in b.instructions)
            if (i.opcode == XTIROpFieldAddr && i.result)
                {
                NSInteger k = [self selfFieldOf:[XTIROperand useWithValueId:i.result.valueId]];
                if (k >= 0 && fl[(NSUInteger)k].type.kind != XTIRTypeKindPtr)
                    [used addIndex:(NSUInteger)k];
                }
    __block BOOL bad = NO;
    NSMutableArray<NSNumber*>* memberTypes = [NSMutableArray array];
    NSMutableArray<NSNumber*>* memberOffsets = [NSMutableArray array];
    [used enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
        // The 32-bit span form: lo and hi are their fields' low words.
        uint32_t t = [self spvType:(self.span32 && (k == 1 || k == 2)) ? [XTIRType u32Type] : fl[k].type];
        if (!t)
            {
            [self because:@"it uses a captured value its Vulkan version cannot hold"];
            bad = YES;
            *stop = YES;
            return;
            }
        uint32_t off = fl[k].byteOffset;
        if (spvNarrowBytes(fl[k].type))
            {
            // The 32-bit word that holds it, shared with any other narrow
            // field in the same word (the fields come in offset order).
            self.narrowShiftOf[@(k)] = @((off & 3) * 8);
            off &= ~3u;
            t = [self.spv typeInt:32];
            if (memberOffsets.count && memberOffsets.lastObject.unsignedIntValue == off)
                {
                self.memberOf[@(k)] = @(memberTypes.count - 1);
                return;
                }
            }
        self.memberOf[@(k)] = @(memberTypes.count);
        [memberTypes addObject:@(t)];
        [memberOffsets addObject:@(off)];
    }];
    if (bad)
        return nil;

    // Module head: memory model, entry point (filled later), LocalSize 64.
    // The args struct (binding 0) and the kernel's Function copy.
    uint32_t argsT = [m newId];
    NSMutableArray* sw = [NSMutableArray arrayWithObject:@(argsT)];
    [sw addObjectsFromArray:memberTypes];
    spvOp(m.globals, SpvOpTypeStruct, sw);
    spvOp(m.decos, SpvOpDecorate, @[ @(argsT), @(SpvDecBlock) ]);
    for (uint32_t mi = 0; mi < memberOffsets.count; mi++)
        {
        spvOp(m.decos, SpvOpMemberDecorate, @[ @(argsT), @(mi), @(SpvDecOffset), memberOffsets[mi] ]);
        spvOp(m.decos, SpvOpMemberDecorate, @[ @(argsT), @(mi), @(SpvDecNonWritable) ]);
        }
    uint32_t argsV = [m newId];
    spvOp(m.globals, SpvOpVariable, @[ @([m pointer:SpvStorageStorageBuffer to:argsT]), @(argsV),
                                       @(SpvStorageStorageBuffer) ]);
    spvOp(m.decos, SpvOpDecorate, @[ @(argsV), @(SpvDecDescriptorSet), @0 ]);
    spvOp(m.decos, SpvOpDecorate, @[ @(argsV), @(SpvDecBinding), @0 ]);
    uint32_t localT = [m newId];
    NSMutableArray* lw = [NSMutableArray arrayWithObject:@(localT)];
    [lw addObjectsFromArray:memberTypes];
    spvOp(m.globals, SpvOpTypeStruct, lw);
    self.localObjType = localT;

    // The span: four i64 push constants — lo, hi, per, and (bug 645) the
    // number of partials the fold entry point has to combine, which a
    // device-reducing kernel reads as its first partial slot (issue #12): the
    // runtime splits one run over several dispatches of at most 65535
    // workgroups, and pushes each dispatch the groups the earlier ones took.
    // The 32-bit span form reads the low word of each (the host writes the
    // same four i64 values either way), and has no 64-bit integer.
    uint32_t i64t = self.span32 ? [m typeInt:32] : [m typeInt:64];
    uint32_t spanT = [m newId];
    spvOp(m.globals, SpvOpTypeStruct, @[ @(spanT), @(i64t), @(i64t), @(i64t), @(i64t) ]);
    spvOp(m.decos, SpvOpDecorate, @[ @(spanT), @(SpvDecBlock) ]);
    for (uint32_t k = 0; k < 4; k++)
        spvOp(m.decos, SpvOpMemberDecorate, @[ @(spanT), @(k), @(SpvDecOffset), @(8 * k) ]);
    uint32_t spanV = [m newId];
    spvOp(m.globals, SpvOpVariable, @[ @([m pointer:SpvStoragePushConstant to:spanT]), @(spanV),
                                       @(SpvStoragePushConstant) ]);

    // The thread's index.
    uint32_t u32t = [m typeInt:32];
    uint32_t uvec3 = [m cached:@"uvec3" op:SpvOpTypeVector words:@[ @(u32t), @3 ] resultFirst:YES];
    uint32_t gidV = [m newId];
    spvOp(m.globals, SpvOpVariable, @[ @([m pointer:SpvStorageInput to:uvec3]), @(gidV), @(SpvStorageInput) ]);
    spvOp(m.decos, SpvOpDecorate, @[ @(gidV), @(SpvDecBuiltIn), @(SpvBuiltInGlobalInvocationId) ]);
    // A device-side reduction (bug 645) when every reduced field is a full
    // 32- or 64-bit value with an operator its type takes: the workgroup is
    // 256 threads, its values combined through Workgroup memory.
    __block BOOL devred = self.redOps != nil && self.reductionFields.count > 0;
    [self.reductionFields enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
        XTIRType* rt = fl[k].type;
        NSString* op = self.redOps[@(k)];
        BOOL isF = rt.kind == XTIRTypeKindF32 || rt.kind == XTIRTypeKindF64;
        BOOL okT = rt.kind == XTIRTypeKindI32 || rt.kind == XTIRTypeKindU32 || rt.kind == XTIRTypeKindI64 ||
                   rt.kind == XTIRTypeKindU64 || isF;
        BOOL okOp = [op isEqualToString:@"+"] || [op isEqualToString:@"*"] || [op isEqualToString:@"min"] ||
                    [op isEqualToString:@"max"] ||
                    (!isF && ([op isEqualToString:@"&"] || [op isEqualToString:@"|"] || [op isEqualToString:@"^"]));
        if (!okT || !okOp)
            devred = NO;
    }];
    // The full form, where the shape allows it (spvFullCmps): the
    // specialization constant the runtime sets for the whole workgroups.
    // A device reduction has one too: a whole workgroup of single items
    // reaches its barriers the same way (issue #12).
    self.fullCmps = self.span32 && (self.reductionFields.count == 0 || devred) ? [self spvFullCmps] : nil;
    self.fullC = 0;
    if (self.fullCmps)
        {
        self.fullC = [m newId];
        spvOp(m.globals, SpvOpSpecConstantFalse, @[ @([m typeBool]), @(self.fullC) ]);
        spvOp(m.decos, SpvOpDecorate, @[ @(self.fullC), @(SpvDecSpecId), @0 ]);
        }
    uint32_t lidV = 0, wgV = 0;
    // An array reduction's workgroup copy needs the invocation's index in its
    // group too (#143).
    BOOL anyTg = NO;
    for (NSUInteger k = 0; self.arrUsed && k < fl.count; k++)
        if ([self.arrUsed containsIndex:k] && spvArrTg([XTIRParMSL arrayReductionOf:k]))
            anyTg = YES;
    if (devred || anyTg)
        {
        lidV = [m newId];
        spvOp(m.globals, SpvOpVariable, @[ @([m pointer:SpvStorageInput to:uvec3]), @(lidV), @(SpvStorageInput) ]);
        spvOp(m.decos, SpvOpDecorate, @[ @(lidV), @(SpvDecBuiltIn), @(SpvBuiltInLocalInvocationId) ]);
        }
    if (devred)
        {
        wgV = [m newId];
        spvOp(m.globals, SpvOpVariable, @[ @([m pointer:SpvStorageInput to:uvec3]), @(wgV), @(SpvStorageInput) ]);
        spvOp(m.decos, SpvOpDecorate, @[ @(wgV), @(SpvDecBuiltIn), @(SpvBuiltInWorkgroupId) ]);
        }

    // Buffers: captured arrays, globals, reductions, in the header's order.
    NSMutableString* meta = [NSMutableString stringWithFormat:@"// xcpar size=%u lo=%u hi=%u", self.objLayout.size,
                                                              fl[1].byteOffset, fl[2].byteOffset];
    if (self.span32)
        [meta appendString:@" span=32"];
    if (self.fullC)
        [meta appendString:@" full"];
    // Workgroups of 256 for every kernel (2026-10-30), as a device reduction
    // already had: the Raspberry Pi 5's V3D ran mandel_deep's kernel 3x
    // slower in groups of 64 (80.9 s against 26.6 s). The runtime sizes its
    // dispatches from this word; a kernel without it keeps 64.
    [meta appendString:@" wg=256"];
    NSMutableArray<NSNumber*>* interface = [NSMutableArray arrayWithObjects:@(gidV), @(argsV), @(spanV), nil];
    if (devred || anyTg)
        [interface addObject:@(lidV)];
    if (devred)
        [interface addObject:@(wgV)];
    __block uint32_t binding = 1;
    [self.bufferFields enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
        XTIRType* et = fl[k].type.pointeeType;
        uint32_t t = [self spvType:et];
        if (!t)
            {
            [self because:@"it uses an array of values its Vulkan version cannot hold"];
            bad = YES;
            *stop = YES;
            return;
            }
        [meta appendFormat:@" buf=%u:%lu:%u", fl[k].byteOffset, (unsigned long)(k - 3), et.byteWidth];
        // A byte array is a buffer of 8-bit integers (#7); a 16-bit one lives
        // in 32-bit words.
        BOOL bytes = spvNarrowBytes(et) == 1;
        BOOL narrow = !bytes && spvNarrowBytes(et) != 0;
        uint32_t v = bytes ? [self spvBuffer:[self.spv typeInt8Storage] stride:1 binding:binding++ readOnly:NO]
                           : [self spvBuffer:narrow ? [self.spv typeInt:32] : t stride:narrow ? 4 : et.byteWidth
                                     binding:binding++ readOnly:NO];
        if (narrow)
            [self.wordBufs addObject:@(v)];
        if (bytes)
            [self.byteBufs addObject:@(v)];
        self.bufVar[@(k)] = @(v);
        [interface addObject:@(v)];
    }];
    if (bad)
        return nil;
    for (NSUInteger gi = 0; gi < self.globals.count; gi++)
        {
        XTIRSymbol* g = [self.module symbolForName:self.globals[gi]];
        XTIRType* gt = g.globalType;
        XTIRType* et = gt.kind == XTIRTypeKindAgg ? [gt.layout fieldTypeAt:0] : gt;
        // An array of structs: the word it is held in (XTParWordStructs).
        if (XTParWordOf(et))
            et = XTParWordOf(et);
        uint32_t t = [self spvType:et];
        if (!t)
            {
            [self because:[NSString stringWithFormat:@"it uses %@, which its Vulkan version cannot hold",
                                                     spvShownName(g.name)]];
            return nil;
            }
        [meta appendFormat:@" glob=%@:%u", self.globals[gi], et.byteWidth];
        BOOL bytesG = spvNarrowBytes(et) == 1;
        BOOL narrowG = !bytesG && spvNarrowBytes(et) != 0;
        uint32_t v = bytesG ? [self spvBuffer:[self.spv typeInt8Storage] stride:1 binding:binding++ readOnly:NO]
                            : [self spvBuffer:narrowG ? [self.spv typeInt:32] : t stride:narrowG ? 4 : et.byteWidth
                                      binding:binding++ readOnly:NO];
        if (narrowG)
            [self.wordBufs addObject:@(v)];
        if (bytesG)
            [self.byteBufs addObject:@(v)];
        self.bufVar[@(-1 - (NSInteger)gi)] = @(v);
        [interface addObject:@(v)];
        }
    // A byte array's buffer needs 8-bit storage: the runtime runs the block
    // on the CPU where the device has none (#7).
    if (self.spv.uses8BitStorage)
        [meta appendString:@" bytes8"];
    [meta appendString:[XTIRParMSL extraMeta]];
    NSMutableArray<NSNumber*>* redVars = [NSMutableArray array];
    NSMutableArray<NSNumber*>* shVars = [NSMutableArray array];
    [self.reductionFields enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
        uint32_t t = [self spvType:fl[k].type];
        if (!t || !self.memberOf[@(k)])
            {
            [self because:@"it reduces a value its Vulkan version cannot hold"];
            bad = YES;
            *stop = YES;
            return;
            }
        // An 8- or 16-bit value or a bool: a 32-bit slot per thread (a third
        // field, the stride), of which the host takes the low bytes.
        BOOL narrow = spvNarrowBytes(fl[k].type) != 0;
        [meta appendFormat:@" red=%u:%u%@", fl[k].byteOffset, fl[k].type.byteWidth, narrow ? @":4" : @""];
        uint32_t v = narrow ? [self spvBuffer:[self.spv typeInt:32] stride:4 binding:binding++ readOnly:NO]
                            : [self spvBuffer:t stride:fl[k].type.byteWidth binding:binding++ readOnly:NO];
        [redVars addObject:@(v)];
        [interface addObject:@(v)];
        if (devred)
            {
            // The workgroup's 256 values of this field.
            uint32_t n256 = [m u32:256];
            uint32_t arrT = [m cached:[NSString stringWithFormat:@"arr256_%u", t] op:SpvOpTypeArray
                                words:@[ @(t), @(n256) ] resultFirst:YES];
            uint32_t pArr = [m pointer:SpvStorageWorkgroup to:arrT];
            uint32_t sv = [m newId];
            spvOp(m.globals, SpvOpVariable, @[ @(pArr), @(sv), @(SpvStorageWorkgroup) ]);
            [shVars addObject:@(sv)];
            [interface addObject:@(sv)];
            }
    }];
    if (bad)
        return nil;
    // The array reductions (#143): `arr=<off>:<bytes>:0` each, the array a
    // storage buffer after the reductions', updated in place with atomics.
    for (NSUInteger k = 0; self.arrUsed && k < fl.count; k++)
        {
        if (![self.arrUsed containsIndex:k])
            continue;
        NSString* aw = [XTIRParMSL arrayReductionOf:k];
        uint32_t et = [self spvType:fl[k].type.pointeeType];
        if (!aw || !et)
            {
            [self because:@"its Vulkan version cannot hold its array reduction's array"];
            return nil;
            }
        BOOL tg = spvArrTg(aw);
        [meta appendFormat:@" arr=%u:%lld:%u", fl[k].byteOffset, XTParArrElems(aw) * 4, tg ? 1u : 0u];
        uint32_t av = [self spvBuffer:et stride:4 binding:binding++ readOnly:NO];
        self.bufVar[spvArrKey(k)] = @(av);
        [interface addObject:@(av)];
        if (tg)
            {
            // The workgroup's copy of the array.
            uint32_t nArr = [m u32:(uint32_t)XTParArrElems(aw)];
            uint32_t arrT = [m cached:[NSString stringWithFormat:@"arrtg_%u_%u", et, nArr] op:SpvOpTypeArray
                                words:@[ @(et), @(nArr) ] resultFirst:YES];
            uint32_t tv = [m newId];
            spvOp(m.globals, SpvOpVariable, @[ @([m pointer:SpvStorageWorkgroup to:arrT]), @(tv), @(SpvStorageWorkgroup) ]);
            self.bufVar[spvArrTgKey(k)] = @(tv);
            [interface addObject:@(tv)];
            }
        }
    // The divide-by-zero flag word: the last binding, so no other moves. The
    // host zeroes it, reads it after the dispatch, and stops the program when
    // an item raised it. As the port.
    self.dzVar = 0;
    if (self.usesDz)
        {
        self.dzVar = [self spvBuffer:[m typeInt:32] stride:4 binding:binding++ readOnly:NO];
        [interface addObject:@(self.dzVar)];
        [meta appendFormat:@" dz=%@", self.dzFile ?: @"?"];
        [meta appendString:[self dzList]];
        }

    // The workgroup-memory budget for read-only tables: 16 KB minus what
    // the device reduction's and array reductions' workgroup copies take.
    {
    uint64_t wgOther = devred ? (uint64_t)self.reductionFields.count * 256 * 4 : 0;
    for (NSUInteger k = 0; self.arrUsed && k < fl.count; k++)
        {
        NSString* aw = [self.arrUsed containsIndex:k] ? [XTIRParMSL arrayReductionOf:k] : nil;
        if (aw && spvArrTg(aw))
            wgOther += (uint64_t)XTParArrElems(aw) * 4;
        }
    uint64_t budget = wgOther >= 16384 ? 0 : 16384 - wgOther;
    self.spvTableComp = [NSMutableDictionary dictionary];
    self.spvTblWg = [NSMutableDictionary dictionaryWithObjectsAndKeys:@(0u), @"used", @(budget), @"budget", nil];
    }
    // The kernel function.
    uint32_t voidT = [m typeVoid];
    uint32_t fnT = [m cached:[NSString stringWithFormat:@"fn%u", voidT] op:SpvOpTypeFunction words:@[ @(voidT) ]
                 resultFirst:YES];
    uint32_t mainId = [m newId];
    self.sf = [self spvNewFunc];
    NSMutableArray<NSNumber*>* header = [NSMutableArray array];
    spvOp(header, SpvOpFunction, @[ @(voidT), @(mainId), @0, @(fnT) ]);
    [self place:[self label]];
    NSUInteger tblInitAt = self.sf.code.count;
    self.localObj = [self localVar:localT];
    if (![self spvDeclareValues])
        return nil;

    // tid, the span, lo and hi: lo = span.lo + tid * per, hi = min(lo + per, span.hi).
    uint32_t gid = [self emit:SpvOpLoad type:uvec3 args:@[ @(gidV) ]];
    uint32_t tid32 = [self emit:SpvOpCompositeExtract type:u32t args:@[ @(gid), @0 ]];
    uint32_t tid = self.span32 ? tid32 : [self emit:SpvOpUConvert type:i64t args:@[ @(tid32) ]];
    uint32_t pI64 = [m pointer:SpvStoragePushConstant to:i64t];
    uint32_t spanLo = [self emit:SpvOpLoad type:i64t
                            args:@[ @([self emit:SpvOpAccessChain type:pI64 args:@[ @(spanV), @([m u32:0]) ]]) ]];
    uint32_t spanHi = [self emit:SpvOpLoad type:i64t
                            args:@[ @([self emit:SpvOpAccessChain type:pI64 args:@[ @(spanV), @([m u32:1]) ]]) ]];
    uint32_t per = [self emit:SpvOpLoad type:i64t
                         args:@[ @([self emit:SpvOpAccessChain type:pI64 args:@[ @(spanV), @([m u32:2]) ]]) ]];
    uint32_t lo = [self emit:SpvOpIAdd type:i64t args:@[ @(spanLo), @([self emit:SpvOpIMul type:i64t
                                                                            args:@[ @(tid), @(per) ]]) ]];
    uint32_t end = [self emit:SpvOpIAdd type:i64t args:@[ @(lo), @(per) ]];
    uint32_t hi = [self emit:SpvOpSelect type:i64t
                        args:@[ @([self emit:SpvOpSLessThan type:[m typeBool] args:@[ @(end), @(spanHi) ]]), @(end),
                                @(spanHi) ]];
    // No divide by zero yet in this thread; the low 32 bits of its first item
    // are what it lowers a site's word to (#1926). As the port.
    self.dzHit = 0;
    self.dzTid = 0;
    if (self.usesDz)
        {
        uint32_t boolT = [m typeBool];
        self.dzHit = [self localVar:boolT];
        uint32_t no = [m constBool:NO];
        [self emit:SpvOpStore words:@[ @(self.dzHit), @(no) ]];
        self.dzTid = self.span32 ? lo : [self emit:SpvOpUConvert type:u32t args:@[ @(lo) ]];
        }
    // Copy the fields in, then set lo and hi.
    for (NSUInteger k = 0; k < memberTypes.count; k++)
        {
        uint32_t mt = memberTypes[k].unsignedIntValue;
        uint32_t src = [self emit:SpvOpAccessChain type:[m pointer:SpvStorageStorageBuffer to:mt]
                             args:@[ @(argsV), @([m u32:(uint32_t)k]) ]];
        uint32_t dst = [self emit:SpvOpAccessChain type:[m pointer:SpvStorageFunction to:mt]
                             args:@[ @(self.localObj), @([m u32:(uint32_t)k]) ]];
        [self emit:SpvOpStore words:@[ @(dst), @([self emit:SpvOpLoad type:mt args:@[ @(src) ]]) ]];
        }
    uint32_t pLocal64 = [m pointer:SpvStorageFunction to:i64t];
    [self emit:SpvOpStore words:@[ @([self emit:SpvOpAccessChain type:pLocal64
                                           args:@[ @(self.localObj), @([m u32:[self.memberOf[@1] unsignedIntValue]]) ]]),
                                   @(lo) ]];
    [self emit:SpvOpStore words:@[ @([self emit:SpvOpAccessChain type:pLocal64
                                           args:@[ @(self.localObj), @([m u32:[self.memberOf[@2] unsignedIntValue]]) ]]),
                                   @(hi) ]];
    // The method's parameter 0 is the object: no variable, every use is a FieldAddr.
    self.sf.pcVar = [self localVar:u32t];
    [self emit:SpvOpStore words:@[ @(self.sf.pcVar), @([m u32:0]) ]];
    uint32_t guard = [self emit:SpvOpSLessThan type:[m typeBool] args:@[ @(lo), @(hi) ]];
    if (self.fullC)
        guard = [self emit:SpvOpLogicalOr type:[m typeBool] args:@[ @(self.fullC), @(guard) ]];
    if (anyTg)
        [self spvArrTgCode:lidV part:1];
    uint32_t merge = [self label];
    if (![self spvBodyMerge:merge guard:guard])
        return nil;
    if (anyTg)
        [self spvArrTgCode:lidV part:2];
    if (devred)
        {
        // Every thread reaches every barrier: one past the range holds its
        // reductions' starting values, which leave the result unchanged.
        uint32_t boolT = [m typeBool];
        uint32_t lidv = [self emit:SpvOpLoad type:uvec3 args:@[ @(lidV) ]];
        uint32_t lid32 = [self emit:SpvOpCompositeExtract type:u32t args:@[ @(lidv), @0 ]];
        uint32_t wgv = [self emit:SpvOpLoad type:uvec3 args:@[ @(wgV) ]];
        uint32_t wg32 = [self emit:SpvOpCompositeExtract type:u32t args:@[ @(wgv), @0 ]];
        // The workgroup's partial slot: its index in this dispatch plus
        // the span's fourth word, the groups the run's earlier dispatches
        // took (header word `goff`, issue #12).
        uint32_t goffL = [self emit:SpvOpLoad type:i64t
                               args:@[ @([self emit:SpvOpAccessChain type:pI64 args:@[ @(spanV), @([m u32:3]) ]]) ]];
        uint32_t goff = self.span32 ? goffL : [self emit:SpvOpUConvert type:u32t args:@[ @(goffL) ]];
        uint32_t slot = [self emit:SpvOpIAdd type:u32t args:@[ @(wg32), @(goff) ]];
        uint32_t scope = [m u32:2];      // Workgroup
        uint32_t sem = [m u32:0x108];    // AcquireRelease | WorkgroupMemory
        __block NSUInteger di = 0;
        [self.reductionFields enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
            XTIRType* rt = fl[k].type;
            NSString* op = self.redOps[@(k)];
            BOOL isF = rt.kind == XTIRTypeKindF32 || rt.kind == XTIRTypeKindF64;
            BOOL sgn = rt.kind == XTIRTypeKindI32 || rt.kind == XTIRTypeKindI64;
            uint32_t t = [self spvType:rt];
            uint32_t sv = shVars[di].unsignedIntValue;
            uint32_t pW = [m pointer:SpvStorageWorkgroup to:t];
            uint32_t src = [self emit:SpvOpAccessChain type:[m pointer:SpvStorageFunction to:t]
                                 args:@[ @(self.localObj), @([m u32:[self.memberOf[@(k)] unsignedIntValue]]) ]];
            uint32_t val = [self emit:SpvOpLoad type:t args:@[ @(src) ]];
            uint32_t mine = [self emit:SpvOpAccessChain type:pW args:@[ @(sv), @(lid32) ]];
            [self emit:SpvOpStore words:@[ @(mine), @(val) ]];
            [self emit:SpvOpControlBarrier words:@[ @(scope), @(scope), @(sem) ]];
            for (uint32_t sw = 128; sw >= 1; sw /= 2)
                {
                uint32_t swc = [m u32:sw];
                uint32_t c = [self emit:SpvOpULessThan type:boolT args:@[ @(lid32), @(swc) ]];
                uint32_t body = [self label];
                uint32_t mrg = [self label];
                [self emit:SpvOpSelectionMerge words:@[ @(mrg), @0 ]];
                [self emit:SpvOpBranchConditional words:@[ @(c), @(body), @(mrg) ]];
                [self place:body];
                uint32_t pa = [self emit:SpvOpAccessChain type:pW args:@[ @(sv), @(lid32) ]];
                uint32_t a = [self emit:SpvOpLoad type:t args:@[ @(pa) ]];
                uint32_t other = [self emit:SpvOpIAdd type:u32t args:@[ @(lid32), @(swc) ]];
                uint32_t pb = [self emit:SpvOpAccessChain type:pW args:@[ @(sv), @(other) ]];
                uint32_t b = [self emit:SpvOpLoad type:t args:@[ @(pb) ]];
                uint32_t r = [self spvCombine:op isF:isF sgn:sgn type:t boolT:boolT a:a b:b];
                uint32_t pc = [self emit:SpvOpAccessChain type:pW args:@[ @(sv), @(lid32) ]];
                [self emit:SpvOpStore words:@[ @(pc), @(r) ]];
                [self emit:SpvOpBranch words:@[ @(mrg) ]];
                [self place:mrg];
                [self emit:SpvOpControlBarrier words:@[ @(scope), @(scope), @(sem) ]];
                }
            uint32_t zero = [m u32:0];
            uint32_t c0 = [self emit:SpvOpIEqual type:boolT args:@[ @(lid32), @(zero) ]];
            uint32_t wbody = [self label];
            uint32_t wmrg = [self label];
            [self emit:SpvOpSelectionMerge words:@[ @(wmrg), @0 ]];
            [self emit:SpvOpBranchConditional words:@[ @(c0), @(wbody), @(wmrg) ]];
            [self place:wbody];
            uint32_t p0 = [self emit:SpvOpAccessChain type:pW args:@[ @(sv), @(zero) ]];
            uint32_t v0 = [self emit:SpvOpLoad type:t args:@[ @(p0) ]];
            uint32_t dst = [self emit:SpvOpAccessChain type:[m pointer:SpvStorageStorageBuffer to:t]
                                 args:@[ redVars[di], @(zero), @(slot) ]];
            [self emit:SpvOpStore words:@[ @(dst), @(v0) ]];
            [self emit:SpvOpBranch words:@[ @(wmrg) ]];
            [self place:wmrg];
            di++;
        }];
        [self emit:SpvOpReturn words:@[]];
        [self emit:SpvOpFunctionEnd words:@[]];
        }
    else
    {
    // Threads past the range write no partials.
    uint32_t inRange = [self emit:SpvOpSLessThan type:[m typeBool] args:@[ @(lo), @(spanHi) ]];
    uint32_t write = [self label], done = [self label];
    [self emit:SpvOpSelectionMerge words:@[ @(done), @0 ]];
    [self emit:SpvOpBranchConditional words:@[ @(inRange), @(write), @(done) ]];
    [self place:write];
    __block NSUInteger ri = 0;
    [self.reductionFields enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
        BOOL narrow = spvNarrowBytes(fl[k].type) != 0;
        // A narrow field shares its 32-bit word: the word, shifted down to it.
        uint32_t mt = narrow ? [self.spv typeInt:32] : [self spvType:fl[k].type];
        uint32_t src = [self emit:SpvOpAccessChain type:[m pointer:SpvStorageFunction to:mt]
                             args:@[ @(self.localObj), @([m u32:[self.memberOf[@(k)] unsignedIntValue]]) ]];
        uint32_t dst = [self emit:SpvOpAccessChain type:[m pointer:SpvStorageStorageBuffer to:mt]
                             args:@[ redVars[ri], @([m u32:0]), @(tid32) ]];
        uint32_t val = [self emit:SpvOpLoad type:mt args:@[ @(src) ]];
        if (narrow)
            val = [self emit:SpvOpShiftRightLogical type:mt
                        args:@[ @(val), @([m u32:[self.narrowShiftOf[@(k)] unsignedIntValue]]) ]];
        [self emit:SpvOpStore words:@[ @(dst), @(val) ]];
        ri++;
    }];
    [self emit:SpvOpBranch words:@[ @(done) ]];
    [self place:done];
    [self emit:SpvOpReturn words:@[]];
    [self emit:SpvOpFunctionEnd words:@[]];
    }
    // A read-only table in Workgroup storage: the workgroup's first
    // invocation stores the constant array into the shared copy, then the
    // barrier, at the head of the entry block (#2161).
    {
    NSMutableArray<NSArray<NSNumber*>*>* wt = [NSMutableArray array];
    for (NSString* tn in self.tables)
        if (self.spvTableComp[tn] && self.spvTableVar[tn])
            [wt addObject:@[ self.spvTableVar[tn], self.spvTableComp[tn] ]];
    if (wt.count)
        {
        if (lidV == 0)
            {
            lidV = [m newId];
            spvOp(m.globals, SpvOpVariable, @[ @([m pointer:SpvStorageInput to:uvec3]), @(lidV), @(SpvStorageInput) ]);
            spvOp(m.decos, SpvOpDecorate, @[ @(lidV), @(SpvDecBuiltIn), @(SpvBuiltInLocalInvocationId) ]);
            [interface addObject:@(lidV)];
            }
        XTSpvFunc* kernelSf = self.sf;
        XTSpvFunc* initSf = [self spvNewFunc];
        self.sf = initSf;
        uint32_t boolT = [m typeBool];
        uint32_t lidLoad = [self emit:SpvOpLoad type:uvec3 args:@[ @(lidV) ]];
        uint32_t lidx = [self emit:SpvOpCompositeExtract type:u32t args:@[ @(lidLoad), @0 ]];
        uint32_t is0 = [self emit:SpvOpIEqual type:boolT args:@[ @(lidx), @([m u32:0]) ]];
        uint32_t thenL = [self label], mergeL = [self label];
        [self emit:SpvOpSelectionMerge words:@[ @(mergeL), @0 ]];
        [self emit:SpvOpBranchConditional words:@[ @(is0), @(thenL), @(mergeL) ]];
        [self place:thenL];
        for (NSArray<NSNumber*>* p in wt)
            [self emit:SpvOpStore words:@[ p[0], p[1] ]];
        [self emit:SpvOpBranch words:@[ @(mergeL) ]];
        [self place:mergeL];
        uint32_t scope = [m u32:2];      // Workgroup
        uint32_t sem = [m u32:0x108];    // AcquireRelease | WorkgroupMemory
        [self emit:SpvOpControlBarrier words:@[ @(scope), @(scope), @(sem) ]];
        self.sf = kernelSf;
        [kernelSf.code insertObjects:initSf.code
                            atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(tblInitAt, initSf.code.count)]];
        }
    }
    if (self.why)
        return nil;

    // The head, now that the interface is known.
    spvOp(m.head, SpvOpMemoryModel, @[ @0, @1 ]);   // Logical, GLSL450
    // A read-only table's Private variable is an interface variable too
    // (declared while the body or a helper was printed).
    for (NSString* tn in self.tables)
        {
        NSNumber* tv = self.spvTableVar[tn];
        if (tv)
            [interface addObject:tv];
        }
    NSMutableArray* ep = [NSMutableArray arrayWithObjects:@5, @(mainId), nil];   // GLCompute
    [ep addObjectsFromArray:spvString(@"main")];
    [ep addObjectsFromArray:interface];
    spvOp(m.head, SpvOpEntryPoint, ep);
    // A device-side fold (bug 645): the workgroups' partials are combined by a
    // SECOND entry point of the same module, dispatched after the kernel, so
    // the dispatch boundary is the synchronisation. A counter one workgroup
    // acquires through is not dependable on the NVIDIA Vulkan driver
    // (measured), and this needs no order the driver may not honour.
    uint32_t foldId = 0;
    if (devred)
        {
        foldId = [m newId];
        NSMutableArray<NSNumber*>* fep = [NSMutableArray arrayWithObjects:@5, @(foldId), nil];
        [fep addObjectsFromArray:spvString(@"par_fold")];
        [fep addObjectsFromArray:@[ @(lidV), @(argsV), @(spanV) ]];
        [fep addObjectsFromArray:redVars];
        [fep addObjectsFromArray:shVars];
        spvOp(m.head, SpvOpEntryPoint, fep);
        }
    spvOp(m.head, SpvOpExecutionMode, @[ @(mainId), @17, @256, @1, @1 ]);   // LocalSize 256 1 1 (header wg=256)
    if (devred)
        spvOp(m.head, SpvOpExecutionMode, @[ @(foldId), @17, @256, @1, @1 ]);
    // The kernel function goes after its helpers (already in funcs).
    [m.funcs addObjectsFromArray:header];
    [self spvFinish:self.sf into:m.funcs];

    // The fold function's body (its entry point is already in the head): one
    // workgroup of 256, each lane accumulating the partials it owns from the
    // identity the block object holds, then the same workgroup tree the
    // kernel's own device reduction runs, and the result in slot 0.
    //
    // The fixed order (#2118): an accuracy-goal block with a float + or *
    // reduction. One item a thread (the runtime's plan, told by the header
    // word `tree`), so each workgroup of 256 is one 256-item group of the
    // range, and the fold takes the groups' partials 256 at a time, level by
    // level, as the CPU does. As the Metal form and the port.
    __block BOOL tree = NO;
    if (devred && !self.fast)
        [self.reductionFields enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
          NSString* rop = self.redOps[@(k)];
          if ((fl[k].type.kind == XTIRTypeKindF32 || fl[k].type.kind == XTIRTypeKindF64) &&
              ([rop isEqualToString:@"+"] || [rop isEqualToString:@"*"]))
              tree = YES;
        }];
    if (devred)
        {
        uint32_t i64f = self.span32 ? [m typeInt:32] : [m typeInt:64];
        uint32_t pI64f = [m pointer:SpvStoragePushConstant to:i64f];
        uint32_t scope = [m u32:2];       // Workgroup
        uint32_t sem = [m u32:0x108];     // AcquireRelease | WorkgroupMemory
        self.sf = [self spvNewFunc];
        NSMutableArray<NSNumber*>* foldHeader = [NSMutableArray array];
        spvOp(foldHeader, SpvOpFunction, @[ @(voidT), @(foldId), @0, @(fnT) ]);
        [self place:[self label]];
        uint32_t flidv = [self emit:SpvOpLoad type:uvec3 args:@[ @(lidV) ]];
        uint32_t flid = [self emit:SpvOpCompositeExtract type:u32t args:@[ @(flidv), @0 ]];
        uint32_t pn = [self emit:SpvOpAccessChain type:pI64f args:@[ @(spanV), @([m u32:3]) ]];
        uint32_t pnload = [self emit:SpvOpLoad type:i64f args:@[ @(pn) ]];
        uint32_t nparts = self.span32 ? pnload : [self emit:SpvOpUConvert type:u32t args:@[ @(pnload) ]];
        __block NSUInteger fdi = 0;
        [self.reductionFields enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
            XTIRType* rt = fl[k].type;
            NSString* op = self.redOps[@(k)];
            BOOL isF = rt.kind == XTIRTypeKindF32 || rt.kind == XTIRTypeKindF64;
            BOOL sgn = rt.kind == XTIRTypeKindI32 || rt.kind == XTIRTypeKindI64;
            uint32_t t = [self spvType:rt];
            uint32_t bT = [m typeBool];
            uint32_t sv = shVars[fdi].unsignedIntValue;
            uint32_t pW = [m pointer:SpvStorageWorkgroup to:t];
            uint32_t pRv = [m pointer:SpvStorageStorageBuffer to:t];
            // The identity the object holds: a lane with no partial of its own
            // leaves the answer unchanged.
            uint32_t idSrc = [self emit:SpvOpAccessChain type:[m pointer:SpvStorageStorageBuffer to:t]
                                   args:@[ @(argsV), @([m u32:[self.memberOf[@(k)] unsignedIntValue]]) ]];
            if (tree)
                {
                [self spvTreeFold:op isF:isF sgn:sgn type:t sh:sv red:redVars[fdi].unsignedIntValue
                         identity:[self emit:SpvOpLoad type:t args:@[ @(idSrc) ]] lid:flid nparts:nparts];
                fdi++;
                return;
                }
            uint32_t acc = [self localVar:t];
            [self emit:SpvOpStore words:@[ @(acc), @([self emit:SpvOpLoad type:t args:@[ @(idSrc) ]]) ]];
            uint32_t jv = [self localVar:u32t];
            [self emit:SpvOpStore words:@[ @(jv), @(flid) ]];
            uint32_t lhead = [self label], lcheck = [self label], lbody = [self label];
            uint32_t lcont = [self label], lmerge = [self label];
            [self emit:SpvOpBranch words:@[ @(lhead) ]];
            [self place:lhead];
            [self emit:SpvOpLoopMerge words:@[ @(lmerge), @(lcont), @0 ]];
            [self emit:SpvOpBranch words:@[ @(lcheck) ]];
            [self place:lcheck];
            uint32_t more = [self emit:SpvOpULessThan type:bT
                                 args:@[ @([self emit:SpvOpLoad type:u32t args:@[ @(jv) ]]), @(nparts) ]];
            [self emit:SpvOpBranchConditional words:@[ @(more), @(lbody), @(lmerge) ]];
            [self place:lbody];
            uint32_t a = [self emit:SpvOpLoad type:t args:@[ @(acc) ]];
            uint32_t jl = [self emit:SpvOpLoad type:u32t args:@[ @(jv) ]];
            uint32_t pb = [self emit:SpvOpAccessChain type:pRv args:@[ redVars[fdi], @([m u32:0]), @(jl) ]];
            uint32_t b = [self emit:SpvOpLoad type:t args:@[ @(pb) ]];
            [self emit:SpvOpStore words:@[ @(acc), @([self spvCombine:op isF:isF sgn:sgn
                                                                   type:t boolT:bT a:a b:b]) ]];
            [self emit:SpvOpBranch words:@[ @(lcont) ]];
            [self place:lcont];
            [self emit:SpvOpStore words:@[ @(jv), @([self emit:SpvOpIAdd type:u32t
                                                           args:@[ @(jl), @([m u32:256]) ]]) ]];
            [self emit:SpvOpBranch words:@[ @(lhead) ]];
            [self place:lmerge];
            uint32_t mine = [self emit:SpvOpAccessChain type:pW args:@[ @(sv), @(flid) ]];
            [self emit:SpvOpStore words:@[ @(mine), @([self emit:SpvOpLoad type:t args:@[ @(acc) ]]) ]];
            [self emit:SpvOpControlBarrier words:@[ @(scope), @(scope), @(sem) ]];
            for (uint32_t sw = 128; sw >= 1; sw /= 2)
                {
                uint32_t swc = [m u32:sw];
                uint32_t c = [self emit:SpvOpULessThan type:bT args:@[ @(flid), @(swc) ]];
                uint32_t tb = [self label], tm = [self label];
                [self emit:SpvOpSelectionMerge words:@[ @(tm), @0 ]];
                [self emit:SpvOpBranchConditional words:@[ @(c), @(tb), @(tm) ]];
                [self place:tb];
                uint32_t pa = [self emit:SpvOpAccessChain type:pW args:@[ @(sv), @(flid) ]];
                uint32_t ta = [self emit:SpvOpLoad type:t args:@[ @(pa) ]];
                uint32_t other = [self emit:SpvOpIAdd type:u32t args:@[ @(flid), @(swc) ]];
                uint32_t pbo = [self emit:SpvOpAccessChain type:pW args:@[ @(sv), @(other) ]];
                uint32_t tbo = [self emit:SpvOpLoad type:t args:@[ @(pbo) ]];
                [self emit:SpvOpStore words:@[ @(pa), @([self spvCombine:op isF:isF sgn:sgn
                                                                    type:t boolT:bT a:ta b:tbo]) ]];
                [self emit:SpvOpBranch words:@[ @(tm) ]];
                [self place:tm];
                [self emit:SpvOpControlBarrier words:@[ @(scope), @(scope), @(sem) ]];
                }
            uint32_t zero = [m u32:0];
            uint32_t c0 = [self emit:SpvOpIEqual type:bT args:@[ @(flid), @(zero) ]];
            uint32_t wb = [self label], wm = [self label];
            [self emit:SpvOpSelectionMerge words:@[ @(wm), @0 ]];
            [self emit:SpvOpBranchConditional words:@[ @(c0), @(wb), @(wm) ]];
            [self place:wb];
            uint32_t s0 = [self emit:SpvOpAccessChain type:pW args:@[ @(sv), @(zero) ]];
            uint32_t dst = [self emit:SpvOpAccessChain type:pRv args:@[ redVars[fdi], @(zero), @(zero) ]];
            [self emit:SpvOpStore words:@[ @(dst), @([self emit:SpvOpLoad type:t args:@[ @(s0) ]]) ]];
            [self emit:SpvOpBranch words:@[ @(wm) ]];
            [self place:wm];
            fdi++;
        }];
        [self emit:SpvOpReturn words:@[]];
        [self emit:SpvOpFunctionEnd words:@[]];
        [m.funcs addObjectsFromArray:foldHeader];
        [self spvFinish:self.sf into:m.funcs];
        }

    // An accuracy block keeps subnormals on every Vulkan device (#2107,
    // #2118 part 4): without DenormPreserve the NVIDIA driver flushes them to
    // zero, and with it keeps them (measured on an RTX 3090, which reports
    // shaderDenormPreserveFloat32 false all the same). Only a kernel that
    // computes in float or double asks; one computing in a pack keeps them in
    // integer arithmetic already (keepSubnormals).
    if (!self.fast && ![XTIRParMSL keepSubnormals] && (m.usesFloat32 || m.usesFloat64))
        {
        m.denorm = YES;
        for (NSNumber* ep in foldId ? @[ @(mainId), @(foldId) ] : @[ @(mainId) ])
            {
            if (m.usesFloat32)
                spvOp(m.head, SpvOpExecutionMode, @[ ep, @(SpvExecutionModeDenormPreserve), @32 ]);
            if (m.usesFloat64)
                spvOp(m.head, SpvOpExecutionMode, @[ ep, @(SpvExecutionModeDenormPreserve), @64 ]);
            }
        }
    NSData* words = [m words];
    if (devred)
        [meta appendString:tree ? @" devred devlast goff tree" : @" devred devlast goff"];
    // spirv= before fast: ParDevice.isFast reads the line's last word.
    [meta appendFormat:@" spirv=%lu", (unsigned long)(words.length / 4)];
    if (self.fast)
        [meta appendString:@" fast"];
    [meta appendString:@"\n"];
    NSMutableData* out = [[meta dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    uint8_t zero = 0;
    [out appendBytes:&zero length:1];
    // The words start on a 4-byte boundary within the text.
    while (out.length % 4)
        [out appendBytes:&zero length:1];
    [out appendData:words];
    return out;
    }

+ (nullable NSData*)spirvForKernel:(XTIRFunction*)run module:(XTIRModule*)module fast:(BOOL)fast
                               why:(NSString* _Nullable* _Nullable)why
    {
    return [self spirvForKernel:run module:module fast:fast redOps:nil why:why];
    }

+ (nullable NSData*)spirvForKernel:(XTIRFunction*)run module:(XTIRModule*)module fast:(BOOL)fast
                            redOps:(nullable NSDictionary<NSNumber*, NSString*>*)redOps
                               why:(NSString* _Nullable* _Nullable)why
    {
    // The 32-bit span form first, which declares no 64-bit integer and so runs
    // on a device without Int64 (the Raspberry Pi 5's V3D); the 64-bit one
    // when anything in the kernel still needs one. As the port (parSpirv).
    XTIRParMSL* n = [XTIRParMSL new];
    n.module = module;
    n.fn = run;
    n.fast = fast;
    n.redOps = redOps;
    n.span32 = YES;
    NSData* narrow = [n spvPrint];
    if (narrow && !n.spv.usesInt64)
        return narrow;
    XTIRParMSL* p = [XTIRParMSL new];
    p.module = module;
    p.fn = run;
    p.fast = fast;
    p.redOps = redOps;
    NSData* out = [p spvPrint];
    if (!out && why)
        *why = p.why;
    return out;
    }

@end
