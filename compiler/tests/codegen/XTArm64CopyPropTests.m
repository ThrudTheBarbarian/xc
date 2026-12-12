// XTArm64CopyPropTests.m — the arm64 copy peephole and conditional branches
// (#1350).
//
// The peephole folds `mov x16, xN` into the next instruction that reads x16
// and drops the move when x16 is dead afterwards. It used to take ANY branch
// as the end of x16's life, so a move whose value was still read after a
// cbz/cbnz/tbz/tbnz, on the fall-through or at the branch's target, was
// deleted and the later read saw a stale register (every Android program
// crashed in its first retain while a retain sequence of this shape was being
// tried). The scan also follows the 32-bit view of the register: `w16` is
// a read or a write of x16. Compiled code does not produce the #1350 shape
// today, and inline asm is hidden from the peepholes, so the rule is checked
// here on text directly.
#import <Foundation/Foundation.h>
#import "XTArm64Backend.h"

@interface XTArm64Backend (CopyPropProbe)
+ (NSString*)peepholeCopyProp:(NSString*)text;
@end

static int gFailures;

static NSString* body(NSArray<NSString*>* lines)
    {
    return [[lines componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"];
    }

// After the peephole, either the move is still there, or no later line reads
// x16 (the read was rewritten or the register was dead).
static void expectMoveKept(const char* what, NSArray<NSString*>* in)
    {
    NSString* got = [XTArm64Backend peepholeCopyProp:body(in)];
    if ([got containsString:@"mov x16, x19"])
        return;
    gFailures++;
    fprintf(stderr, "  FAIL: %s — the move was dropped:\n%s\n", what, got.UTF8String);
    }

static void expectMoveDropped(const char* what, NSArray<NSString*>* in)
    {
    NSString* got = [XTArm64Backend peepholeCopyProp:body(in)];
    if (![got containsString:@"mov x16, x19"] && [got containsString:@"lsr x17, x19, #32"])
        return;
    gFailures++;
    fprintf(stderr, "  FAIL: %s — the move should fold away:\n%s\n", what, got.UTF8String);
    }

int runArm64CopyPropTests(void)
    {
    gFailures = 0;
    @autoreleasepool
        {
        // The case from #1350: x16 read on the fall-through after a cbz.
        expectMoveKept("read on the fall-through of cbz", @[
            @"    mov x16, x19", @"    lsr x17, x16, #32", @"    cbz x17, .Ltag",
            @"    ldur w17, [x16, #-4]", @"    ret", @".Ltag:", @"    ret" ]);
        // x16 read at the target of a cbnz.
        expectMoveKept("read at the target of cbnz", @[
            @"    mov x16, x19", @"    lsr x17, x16, #32", @"    cbnz x17, .Lt",
            @"    ret", @".Lt:", @"    ldr x0, [x16]", @"    ret" ]);
        // x16 read at the target of a b.<cond>.
        expectMoveKept("read at the target of b.lo", @[
            @"    mov x16, x19", @"    lsr x17, x16, #32", @"    cmp x17, #0", @"    b.lo .Lt",
            @"    ret", @".Lt:", @"    ldr x0, [x16]", @"    ret" ]);
        // A later read through the 32-bit view keeps it.
        expectMoveKept("read as w16 later", @[
            @"    mov x16, x19", @"    lsr x17, x16, #32", @"    str w16, [x0]", @"    ret" ]);
        // A 32-bit write replaces the whole register: the later x16 read
        // sees the new value, so the move still folds away.
        expectMoveDropped("overwritten as w16 before the read", @[
            @"    mov x16, x19", @"    lsr x17, x16, #32", @"    cbz x17, .Lt",
            @"    uxtb w16, w17", @"    mov x0, x16", @"    ret", @".Lt:", @"    ret" ]);
        // movk keeps the rest of its destination: a read, so the move stays.
        expectMoveKept("movk keeps the rest", @[
            @"    mov x16, x19", @"    lsr x17, x16, #32", @"    movk x16, #1, lsl #48",
            @"    mov x0, x16", @"    ret" ]);
        // Dead on both paths: the move still folds away.
        expectMoveDropped("dead on both paths of cbz", @[
            @"    mov x16, x19", @"    lsr x17, x16, #32", @"    cbz x17, .Lt",
            @"    mov x16, #0", @"    ret", @".Lt:", @"    ret" ]);
        }
    fprintf(stderr, "  arm64 copy peephole: %s\n", gFailures == 0 ? "ok" : "FAILED");
    return gFailures;
    }
