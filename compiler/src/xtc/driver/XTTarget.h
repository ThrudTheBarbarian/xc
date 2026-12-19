// XTTarget.h — the target table: one row per target, found by its -A token.
//
// private:docs/Design/targets.md. A target is named by one token, canonical
// cpu-os[-env|-libc] (arm64-macos, x86_64-linux, arm64-android, ...), with
// today's short names and the gcc/clang triples as aliases of the same row.
// The port's Target.xc holds the same rows, field for field, in the same order.
//
// Step 1: the rows name the target and carry `legacy`, the -A spelling the
// option parser still decides by; the decisions move onto row fields one group
// at a time after this.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface XTTarget : NSObject
@property(nonatomic, readonly, copy) NSString* name;      // canonical token
@property(nonatomic, readonly, copy) NSArray<NSString*>* aliases;
@property(nonatomic, readonly, copy) NSString* cpu;       // arm64, x86_64, armv7, wasm32, m68k, 6502
@property(nonatomic, readonly) NSInteger cpuVariant;      // 68000 / 68030 on m68k; 0 elsewhere
@property(nonatomic, readonly, copy) NSString* os;        // macos, ios, android, linux, windows, xtos, web, tos, xt
@property(nonatomic, readonly, copy, nullable) NSString* env;  // simulator, or nil
@property(nonatomic, readonly, copy) NSString* libc;      // darwin, bionic, glibc, musl, msvcrt, xtos, none
@property(nonatomic, readonly, copy) NSString* legacy;    // the -A spelling the parser decides by today
@property(nonatomic, readonly, copy) NSString* backend;   // platform key: front end target, opt profile (arm64, x86_64, win64, arm9, atarist, wasm32, xt6502)
@property(nonatomic, readonly, copy) NSString* codegen;   // the code generator, xcc-cg-<codegen>
// support/<dir>/lib searched before support/generic/lib, in order; empty for
// 6502, whose layout names its platform.
@property(nonatomic, readonly, copy) NSArray<NSString*>* supportChain;
// The third-party tree's platform layer, searched before the arch's directory
// (ios, ios-sim, android), or nil.
@property(nonatomic, readonly, copy, nullable) NSString* platformLayer;
// The calling convention: darwin64, aapcs64, sysv, win64, aapcs-vfp, wasm, m68k, xt6502.
@property(nonatomic, readonly, copy) NSString* abi;
// arm64: the baseline has the LSE atomics (Apple Silicon); NO for plain armv8-a
// (Android's floor, a Pi 4's A72). NO elsewhere, where it means nothing.
@property(nonatomic, readonly) BOOL lseAtomics;
/// `new C` gets the 8-byte instance header (magic + refcount) from
/// _xtc_alloc_object, and vtables carry the dealloc as a fourth header word
/// (private:docs/Design/compact-object-header.md).
@property(nonatomic, readonly) BOOL compactObjects;
/// arm64: loop heads aligned to 2^loopAlign bytes (0: none). 5 on Apple's
/// cores, where a 32-byte boundary took sort_small 14% and sieve 4.5% faster
/// on an M3 Max; 0 on a Pi 5's A76, where the suite came out even.
@property(nonatomic, readonly) NSUInteger loopAlign;
- (XTTarget*)withLoopAlign:(NSUInteger)p2;
/// arm64: loops whose test is a short-circuit chain rotate (not on Apple's
/// cores, where the unrotated loop is as fast; on the Pi 5 sort_small's
/// insertion loop goes 4.50 s -> 3.54 s).
@property(nonatomic, readonly) BOOL rotateChain;
- (XTTarget*)withRotateChain;
/// An ELF image records DT_RUNPATH: $ORIGIN, then the directory of each
/// shared library it needs (#1618). The Linux rows; android carries none.
@property(nonatomic, readonly) BOOL runpath;
- (XTTarget*)withRunpath;
// The Apple SDK whose frameworks `#import <F>` may name (macosx, iphoneos,
// iphonesimulator), or nil: frameworks are on exactly when it is set.
@property(nonatomic, readonly, copy, nullable) NSString* appleSdk;
// The par kernel forms the target's runtime can run: metal, ptx, spirv, wgsl.
@property(nonatomic, readonly, copy) NSArray<NSString*>* parKernels;
// The matrix-multiply kernels idiom-matmul calls at -O2+: sme (arm64 macOS,
// checked for at run time), x86 (one per vector tier), or nil.
@property(nonatomic, readonly, copy, nullable) NSString* matmul;
// The executable format: macho, elf-pie, elf-dyn, elf-static, elf32-dyn, pe,
// wasm, prg, xex.
@property(nonatomic, readonly, copy) NSString* exeFormat;
// arm64 so far: the runtime files from support/arm64/runtime (crt, runtime),
// an ELF executable's PT_INTERP, and its DT_NEEDED before the program's own.
@property(nonatomic, readonly, copy, nullable) NSString* crt;
@property(nonatomic, readonly, copy, nullable) NSString* runtime;
@property(nonatomic, readonly, copy, nullable) NSString* interp;
@property(nonatomic, readonly, copy) NSArray<NSString*>* needed;
// A bundle's platform directory, <os>-<cpu> (the port's --bundle writes it).
@property(nonatomic, readonly, copy) NSString* bundlePlatform;
// A library's file extensions, in the order `#import <X>` tries lib<X>.<ext>.
@property(nonatomic, readonly, copy) NSArray<NSString*>* libExts;
// -fbounds-check's reporter, linked from support/<cpu>/runtime (macOS and iOS:
// a backtrace with arguments), or "" where Checked.xc reports instead.
@property(nonatomic, readonly, copy) NSString* checkedRuntime;
// The clang target a C program is compiled for when it is not the host's
// (the C path), or "" where a C program builds only on the host.
@property(nonatomic, readonly, copy) NSString* cTriple;
// Layout and dispatch, one value per back end (set from `backend`):
@property(nonatomic, readonly) NSUInteger pointerWidth; // 8, 4, or 3 (xt6502: lo, hi, bank)
@property(nonatomic, readonly) NSUInteger countWidth;   // an allocation header's count field: 4, or 2
@property(nonatomic, readonly) NSUInteger fieldAlign;   // a struct field's alignment cap: 8, 2 (m68k), 1 (xt6502)
@property(nonatomic, readonly) NSUInteger tailAlign;    // what sizeof rounds up to: 8, or 2 (m68k)
@property(nonatomic, readonly) BOOL itables;            // classes carry the conformance itable
@property(nonatomic, readonly) BOOL itableAlways;       // protocol calls always go through it
@property(nonatomic, readonly) BOOL nativeVarargs;      // a variadic's arguments ride the C ABI
@property(nonatomic, readonly) BOOL threads;            // a par block has threads to run on
// How C passes a _Float16 or __bf16: "F32" (its bits in the low half of an FP
// register, as a float's are), "U32" (in a core register, arm9's soft-float
// convention), or "" where C has neither type.
@property(nonatomic, readonly, copy) NSString* cPackCarrier;

// Every row, in the order both compilers list them.
+ (NSArray<XTTarget*>*)rows;
// The row a -A token names (its canonical name or an alias), or nil.
+ (nullable XTTarget*)rowForToken:(NSString*)token;
// The library defines the row generates (target-table step 3): ARCH_<cpu>,
// OS_<os>, OS_darwin (macos, ios), OS_unix (macos, ios, linux, android),
// LIBC_<libc> (not for none), ENV_<env>; each defined as 1, in this order.
- (NSArray<NSString*>*)macros;
// The row's prebuilt libRuntime under a support root
// (<support>/runtime-lib/<name>/libRuntime.<ext>, the first of libExts that
// exists), or nil.
- (nullable NSString*)runtimeLibInSupport:(NSString*)support;
// --print-target: the row, one field per line, as the port prints it.
- (NSString*)describe;
@end

NS_ASSUME_NONNULL_END
