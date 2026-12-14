// XTAggInitRelay.m — see the header for why this exists.
#import "XTAggInitRelay.h"
#import "XTIRLayout.h"
#import "XTIRType.h"

@implementation XTAggInitRelay

// Backend footprint of a type: an aggregate is the sum of its (recursively
// sized) fields, anything else is whatever the backend says the leaf is.
+ (NSUInteger)backendSizeOf:(XTIRType*)t
                widthOfLeaf:(NSUInteger (^)(XTIRType*))widthOfLeaf
    {
    if (t.kind == XTIRTypeKindAgg && t.layout)
        {
        if (t.layout.isArray)
            return MAX((NSUInteger)t.layout.elementCount * [self backendSizeOf:t.layout.elementType widthOfLeaf:widthOfLeaf],
                       (NSUInteger)t.layout.size);
        NSUInteger total = 0;
        for (XTIRLayoutField* f in t.layout.fields)
            total += [self backendSizeOf:f.type widthOfLeaf:widthOfLeaf];
        // Honour the padded layout size (bug 015): a struct's trailing alignment
        // pad is part of its footprint, so an array of it (and the read stride)
        // uses the padded size — the DST cursor must advance by it too.
        if (total < t.layout.size)
            total = t.layout.size;
        return total;
        }
    return widthOfLeaf(t);
    }

// Width of a field in the *IR* image. XTIRType.byteWidth reports 0 for Ptr and
// Agg, so read the width off the layout itself — the gap to the next field's
// offset (or to the layout's end for the last one). That keeps the pointer
// width whatever the front end chose for this target (2 or 3) without having
// to re-derive it.
+ (NSUInteger)irWidthOfField:(NSUInteger)idx inLayout:(XTIRLayout*)lay
    {
    NSUInteger start = [lay fieldOffsetAt:idx];
    NSUInteger end = (idx + 1 < lay.fieldCount)
                         ? [lay fieldOffsetAt:idx + 1]
                         : lay.size;
    return (end > start) ? end - start : 0;
    }

+ (void)relayInto:(uint8_t*)dst
           dstLen:(NSUInteger)dstLen
        dstOffset:(NSUInteger)dstOffset
             from:(const uint8_t*)src
           srcLen:(NSUInteger)srcLen
        srcOffset:(NSUInteger)srcOffset
           layout:(XTIRLayout*)lay
      widthOfLeaf:(NSUInteger (^)(XTIRType*))widthOfLeaf
        bigEndian:(BOOL)bigEndian
    {
    // The destination is addressed at the SAME recorded field offsets as the
    // source — the front end lays fields out once (with the per-target
    // field-alignment cap, blewit #5) and the backends read the layout
    // verbatim, so the relay's remaining jobs are the endianness flip and
    // tolerating a leaf whose backend width differs from the image's span.
    // (It used to advance a private prefix-sum cursor, a third offset model
    // that only agreed with the backends while everything packed tightly.)
    // By index, not through `fields`, which builds an object for every
    // element of an array layout: a short image of a large array stops at
    // the image's end (#1509).
    for (NSUInteger i = 0; i < lay.fieldCount; i++)
        {
        XTIRType* t = [lay fieldTypeAt:i];
        NSUInteger srcOff = srcOffset + [lay fieldOffsetAt:i];
        if (srcOff >= srcLen)
            break; // past a short image: the rest is the zero tail
        NSUInteger dstCur = dstOffset + [lay fieldOffsetAt:i];
        NSUInteger dstW = [self backendSizeOf:t widthOfLeaf:widthOfLeaf];

        if (t.kind == XTIRTypeKindAgg && t.layout)
            {
            [self relayInto:dst
                     dstLen:dstLen
                  dstOffset:dstCur
                       from:src
                     srcLen:srcLen
                  srcOffset:srcOff
                     layout:t.layout
                widthOfLeaf:widthOfLeaf
                  bigEndian:bigEndian];
            continue;
            }

        // The image span to the next field includes any inter-field padding;
        // copy only the leaf's real width so pad bytes never smear.
        NSUInteger srcW = [self irWidthOfField:i inLayout:lay];

        NSUInteger n = MIN(srcW, dstW);
        // Little-endian copy; a narrow source zero-extends into a wider slot.
        for (NSUInteger b = 0; b < n; b++)
            {
            if (srcOff + b >= srcLen)
                break; // short image: tail is zero
            if (dstCur + b >= dstLen)
                break;
            dst[dstCur + b] = src[srcOff + b];
            }
        if (bigEndian && dstW > 1 && dstCur + dstW <= dstLen)
            {
            for (NSUInteger k = 0; k < dstW / 2; k++)
                {
                uint8_t tmp = dst[dstCur + k];
                dst[dstCur + k] = dst[dstCur + dstW - 1 - k];
                dst[dstCur + dstW - 1 - k] = tmp;
                }
            }
        }
    }

// The bytes an aggregate's image fills on this target: the full layout
// footprint, including the trailing tail pad (which the old per-field sum
// dropped at top level while including it for NESTED aggregates; with
// recorded offsets the layout.size is authoritative for both).
+ (NSUInteger)extentOf:(XTIRLayout*)layout
           widthOfLeaf:(NSUInteger (^)(XTIRType*))widthOfLeaf
    {
    if (!layout || !widthOfLeaf)
        return 0;
    NSUInteger total = layout.size;
    if (layout.isArray)
        total = MAX(total, (NSUInteger)layout.elementCount * [self backendSizeOf:layout.elementType widthOfLeaf:widthOfLeaf]);
    else
        for (XTIRLayoutField* f in layout.fields)
            {
            NSUInteger end = f.byteOffset + [self backendSizeOf:f.type widthOfLeaf:widthOfLeaf];
            if (end > total)
                total = end;
            }
    return total;
    }

+ (NSData*)relay:(NSData*)src
          layout:(XTIRLayout*)layout
     widthOfLeaf:(NSUInteger (^)(XTIRType*))widthOfLeaf
       bigEndian:(BOOL)bigEndian
    {
    if (!layout || !widthOfLeaf)
        return src;
    NSUInteger total = [self extentOf:layout widthOfLeaf:widthOfLeaf];
    if (total == 0)
        return src;
    // Only as far as the image goes: the offsets are the same in both, and a
    // leaf can be wider here than in the image (8 bytes at most), so past a
    // short image's end plus 8 there is only the zero tail, which the caller
    // writes as one fill (#1509).
    if (total > src.length + 8)
        total = src.length + 8;

    NSMutableData* out = [NSMutableData dataWithLength:total];
    [self relayInto:out.mutableBytes
             dstLen:total
          dstOffset:0
               from:src.bytes
             srcLen:src.length
          srcOffset:0
             layout:layout
        widthOfLeaf:widthOfLeaf
          bigEndian:bigEndian];
    return out;
    }

@end
