// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// Keys.xc — the key types. Each kind of key is its own class, so a key of one
// kind cannot be passed where another is wanted. A private or symmetric key
// keeps its bytes in a secret: field: wiped when the object is freed, kept out
// of swap where the system allows. Its bytes come out only through
// secretBytes(), as a secret Data.
//
//     SymmetricKey* k = SymmetricKey.generate(32);
//     X25519PrivateKey* mine = X25519PrivateKey.generate();
//     Data* pub = mine.publicKey().bytes();                // send this
//     secret: Data* shared = mine.agree(X25519PublicKey.withBytes(theirs));
//
// generate() returns null if the system's random source fails.
#import "Foundation.xc"
#import "Memory.xc"
#import "SecureRandom.xc"
#import "X25519.xc"

// A key for a symmetric cipher or MAC: 16, 24 or 32 bytes.
class SymmetricKey
    {
    secret: u8 _bytes[32];
    u32 _length;

    static bool _validLength(u32 n) { return n == 16 || n == 24 || n == 32; }

    // A new random key of n bytes (16, 24 or 32), or null.
    static SymmetricKey* generate(u32 n)
        {
        if (!SymmetricKey._validLength(n))
            return (SymmetricKey*)0;
        SymmetricKey* k = new SymmetricKey();
        if (!SecureRandom.fill(&k._bytes[0], n))
            return (SymmetricKey*)0;
        k._length = n;
        return k;
        }

    // A key holding d's bytes (16, 24 or 32 of them), or null.
    static SymmetricKey* withSecret(secret: Data* d)
        {
        if (declassify(d == (Data*)0))
            return (SymmetricKey*)0;
        u32 n = declassify(d.length());
        if (!SymmetricKey._validLength(n))
            return (SymmetricKey*)0;
        SymmetricKey* k = new SymmetricKey();
        secret: u8* s = d.bytes();
        for (u32 i = 0; i < n; i++)
            k._bytes[i] = s[i];
        k._length = n;
        return k;
        }

    u32 length(void) { return _length; }

    // A copy of the key's bytes, as a secret Data.
    secret: Data* secretBytes(void)
        {
        secret: Data* d = Data.withLength(_length);
        secret: u8* o = d.bytes();
        for (u32 i = 0; i < _length; i++)
            o[i] = _bytes[i];
        return d;
        }

    // The bytes in place, for the ciphers in this framework.
    secret: u8* _raw(void) { return &_bytes[0]; }
    }

// An X25519 public key: 32 bytes, any value (RFC 7748 decodes every one).
class X25519PublicKey
    {
    u8 _bytes[32];

    static X25519PublicKey* withBytes(Data* d)
        {
        if (d == (Data*)0 || d.length() != 32)
            return (X25519PublicKey*)0;
        X25519PublicKey* k = new X25519PublicKey();
        u8* s = d.bytes();
        for (u32 i = 0; i < 32; i++)
            k._bytes[i] = s[i];
        return k;
        }

    Data* bytes(void) { return Data.withBytes(&_bytes[0], 32); }

    u8* _raw(void) { return &_bytes[0]; }
    }

// An X25519 private key: a 32-byte scalar.
class X25519PrivateKey
    {
    secret: u8 _bytes[32];

    static X25519PrivateKey* generate(void)
        {
        X25519PrivateKey* k = new X25519PrivateKey();
        if (!SecureRandom.fill(&k._bytes[0], 32))
            return (X25519PrivateKey*)0;
        return k;
        }

    static X25519PrivateKey* withSecret(secret: Data* d)
        {
        if (declassify(d == (Data*)0) || declassify(d.length()) != 32)
            return (X25519PrivateKey*)0;
        X25519PrivateKey* k = new X25519PrivateKey();
        secret: u8* s = d.bytes();
        for (u32 i = 0; i < 32; i++)
            k._bytes[i] = s[i];
        return k;
        }

    X25519PublicKey* publicKey(void)
        {
        X25519PublicKey* p = new X25519PublicKey();
        X25519.base(&p._bytes[0], &_bytes[0]);
        return p;
        }

    // The 32-byte shared secret with a peer's public key, or null when it is
    // all zero (a low-order peer point; RFC 7748 §6.1).
    secret: Data* agree(X25519PublicKey* peer)
        {
        if (peer == (X25519PublicKey*)0)
            return (Data*)0;
        secret: Data* d = Data.withLength(32);
        X25519.scalarMult(d.bytes(), &_bytes[0], peer._raw());
        if (X25519.isZero(d.bytes()))
            return (Data*)0;
        return d;
        }

    secret: Data* secretBytes(void)
        {
        secret: Data* d = Data.withLength(32);
        secret: u8* o = d.bytes();
        for (u32 i = 0; i < 32; i++)
            o[i] = _bytes[i];
        return d;
        }
    }
