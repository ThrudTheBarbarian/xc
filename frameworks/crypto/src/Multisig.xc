// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// Multisig.xc — k-of-n Ed25519 multi-signature verification over one
// message: at least k of the n known public keys must have signed it.
//
//     Data* keys = ...;    // n Ed25519 public keys, 32 bytes each, in a row
//     Data* sigs = ...;    // n signature slots, 64 bytes each, in the same
//                          // order; an all-zero slot means that key did not sign
//     bool ok = Multisig.verifyData(message, keys, sigs, 3);
//
// Verification is strict: every key must be the canonical encoding of a
// point not of small order and all n keys must be distinct; every non-zero
// signature slot must be distinct and a valid Ed25519 signature of message
// under the key in its slot; at least k slots must hold a signature; k must
// be between 1 and n. Null, truncated or oversized inputs return false, and
// no input of any bytes can crash verification. Verification handles public
// data only.
#import "Foundation.xc"
#import "Ed25519.xc"

class Multisig
    {
    // Whether all 32 bytes at a and b are equal (public data).
    static bool _same32(u8* a, u8* b)
        {
        u32 diff = (u32)0;
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
            diff = diff | (u32)(a[i] ^ b[i]);
        return diff == (u32)0;
        }

    // Whether all 64 bytes at a and b are equal.
    static bool _same64(u8* a, u8* b)
        {
        u32 diff = (u32)0;
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1)
            diff = diff | (u32)(a[i] ^ b[i]);
        return diff == (u32)0;
        }

    // Whether a 64-byte slot is empty (all zero), meaning that key did not
    // sign. A valid Ed25519 signature can never be all zero.
    static bool _emptySlot(u8* s)
        {
        u32 acc = (u32)0;
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1)
            acc = acc | (u32)s[i];
        return acc == (u32)0;
        }

    // Verify that at least k of the n keys in keys signed the msgLen bytes
    // at msg. keys is n Ed25519 public keys (32 bytes each, n >= 1);
    // sigs is n signature slots (64 bytes each) in the same order, where an
    // all-zero slot is a key that did not sign; k is between 1 and n.
    // False on null input, wrong lengths, k out of range, a malformed or
    // small-order or duplicate key, a malformed or duplicate signature, a
    // signature that does not verify under its own slot's key, or fewer
    // than k signatures.
    static bool verify(u8* msg, u32 msgLen, Data* keys, Data* sigs, u32 k)
        {
        if (msg == (u8*)0 || keys == (Data*)0 || sigs == (Data*)0)
            return false;
        u32 kl = keys.length();
        u32 sl = sigs.length();
        if (kl == (u32)0 || (kl % (u32)32) != (u32)0)
            return false;
        u32 n = kl / (u32)32;
        if (k < (u32)1 || k > n)
            return false;
        if ((u64)sl != (u64)n * (u64)64)
            return false;
        u8* kb = keys.bytes();
        u8* sb = sigs.bytes();
        // Every key slot must be a valid key and all must be distinct.
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            {
            u8* ki = kb + (u32)32 * i;
            i64 point[64];
            if (!Ed25519.decodePoint(&point[0], ki))
                return false;
            if (Ed25519.pointSmallOrder(&point[0]))
                return false;
            for (u32 j = (u32)0; j < i; j = j + (u32)1)
                if (Multisig._same32(ki, kb + (u32)32 * j))
                    return false;
            }
        // Every signature slot is either empty or a distinct valid signature
        // under the key in the same slot; at least k slots must be filled.
        u32 signedCount = (u32)0;
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            {
            u8* si = sb + (u32)64 * i;
            if (Multisig._emptySlot(si))
                continue;
            for (u32 j = (u32)0; j < i; j = j + (u32)1)
                {
                u8* sj = sb + (u32)64 * j;
                if (!Multisig._emptySlot(sj) && Multisig._same64(si, sj))
                    return false;
                }
            if (!Ed25519.verify(msg, msgLen, si, kb + (u32)32 * i))
                return false;
            signedCount = signedCount + (u32)1;
            }
        return signedCount >= k;
        }

    // The same with message as a Data; null returns false.
    static bool verifyData(Data* msg, Data* keys, Data* sigs, u32 k)
        {
        if (msg == (Data*)0)
            return false;
        return Multisig.verify(msg.bytes(), msg.length(), keys, sigs, k);
        }
    }
