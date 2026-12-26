// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// ChaChaPoly.xc — authenticated encryption with ChaCha20-Poly1305 (RFC 8439
// §2.8) and XChaCha20-Poly1305 (draft-irtf-cfrg-xchacha §2.3).
//
//     SymmetricKey* key = SymmetricKey.generate(32);
//     Data* box = ChaChaPoly.seal(key, plaintext, aad);    // nonce || ciphertext || tag
//     secret: Data* pt = ChaChaPoly.open(key, box, aad);   // null if anything was changed
//
// seal picks the nonce at random. ChaChaPoly's nonce is 12 bytes, so one key
// should seal no more than about 2^32 messages with random nonces;
// XChaChaPoly's is 24 bytes, safe to pick at random without that limit.
// sealWithNonce/openWithNonce take the nonce from the caller, for protocols
// that fix it themselves (a counter, say); a nonce must never repeat under
// one key. aad, data authenticated but not encrypted, may be null.
//
// open checks the tag (in constant time) before it decrypts anything, and
// returns the plaintext as a secret Data, or null.
#import "Foundation.xc"
#import "Memory.xc"
#import "SecureRandom.xc"
#import "ChaCha20.xc"
#import "Poly1305.xc"
#import "Keys.xc"

class ChaChaPoly
    {
    static u32 nonceLength(void) { return 12; }
    static u32 tagLength(void) { return 16; }

    // The tag over aad and ciphertext (RFC 8439 §2.8): the one-time key is
    // the first 32 bytes of block 0.
    static void _tag(u8* tag, secret: u8* key, u8* nonce, u8* aad, u32 aadLen, u8* ct, u32 ctLen)
        {
        secret: u8 otk[64];
        ChaCha20.block(&otk[0], key, 0, nonce);
        u8 zeros[16];
        for (u32 i = 0; i < 16; i++)
            zeros[i] = 0;
        Poly1305* m = new Poly1305();
        m.start(&otk[0]);
        m.update(aad, aadLen);
        m.update(&zeros[0], (16 - aadLen % 16) % 16);
        m.update(ct, ctLen);
        m.update(&zeros[0], (16 - ctLen % 16) % 16);
        u8 lens[16];
        for (u32 i = 0; i < 8; i++)
            {
            lens[i] = (u8)((u64)aadLen >> (u64)(i * 8));
            lens[8 + i] = (u8)((u64)ctLen >> (u64)(i * 8));
            }
        m.update(&lens[0], 16);
        m.finish(tag);
        }

    // Encrypt n bytes of p into out (n bytes) and write the 16-byte tag.
    static void _seal(secret: u8* key, u8* nonce, u8* p, u32 n, u8* aad, u32 aadLen, u8* out, u8* tag)
        {
        ChaCha20.xor(key, nonce, 1, p, out, n);
        ChaChaPoly._tag(tag, key, nonce, aad, aadLen, out, n);
        }

    // Check the tag over aad and n bytes of ciphertext, then decrypt into out.
    static bool _open(secret: u8* key, u8* nonce, u8* ct, u32 n, u8* tag, u8* aad, u32 aadLen, u8* out)
        {
        u8 want[16];
        ChaChaPoly._tag(&want[0], key, nonce, aad, aadLen, ct, n);
        if (!Memory.equal((pointer)&want[0], (pointer)tag, 16))
            return false;
        ChaCha20.xor(key, nonce, 1, ct, out, n);
        return true;
        }

    static u8* _aadBytes(Data* aad) { return aad != (Data*)0 ? aad.bytes() : (u8*)0; }
    static u32 _aadLength(Data* aad) { return aad != (Data*)0 ? aad.length() : 0; }

    // ciphertext || tag under a caller's 12-byte nonce, or null for a key
    // that is not 32 bytes or a nonce that is not 12.
    static Data* sealWithNonce(SymmetricKey* key, Data* nonce, Data* plaintext, Data* aad)
        {
        if (key == (SymmetricKey*)0 || key.length() != 32 || nonce == (Data*)0 || nonce.length() != 12 || plaintext == (Data*)0)
            return (Data*)0;
        u32 n = plaintext.length();
        Data* out = Data.withLength(n + 16);
        ChaChaPoly._seal(key._raw(), nonce.bytes(), plaintext.bytes(), n,
                         ChaChaPoly._aadBytes(aad), ChaChaPoly._aadLength(aad), out.bytes(), out.bytes() + n);
        return out;
        }

    // The plaintext of ciphertext || tag under a caller's nonce, or null when
    // the tag does not match (or the key, nonce or box has the wrong length).
    static secret: Data* openWithNonce(SymmetricKey* key, Data* nonce, Data* box, Data* aad)
        {
        if (key == (SymmetricKey*)0 || key.length() != 32 || nonce == (Data*)0 || nonce.length() != 12
            || box == (Data*)0 || box.length() < 16)
            return (Data*)0;
        u32 n = box.length() - 16;
        secret: Data* out = Data.withLength(n);
        if (!ChaChaPoly._open(key._raw(), nonce.bytes(), box.bytes(), n, box.bytes() + n,
                              ChaChaPoly._aadBytes(aad), ChaChaPoly._aadLength(aad), out.bytes()))
            return (Data*)0;
        return out;
        }

    // nonce || ciphertext || tag, under a random 12-byte nonce.
    static Data* seal(SymmetricKey* key, Data* plaintext, Data* aad)
        {
        if (key == (SymmetricKey*)0 || key.length() != 32 || plaintext == (Data*)0)
            return (Data*)0;
        u32 n = plaintext.length();
        Data* out = Data.withLength(12 + n + 16);
        u8* o = out.bytes();
        if (!SecureRandom.fill(o, 12))
            return (Data*)0;
        ChaChaPoly._seal(key._raw(), o, plaintext.bytes(), n,
                         ChaChaPoly._aadBytes(aad), ChaChaPoly._aadLength(aad), o + 12, o + 12 + n);
        return out;
        }

    // The plaintext of a box from seal, or null.
    static secret: Data* open(SymmetricKey* key, Data* box, Data* aad)
        {
        if (key == (SymmetricKey*)0 || key.length() != 32 || box == (Data*)0 || box.length() < 28)
            return (Data*)0;
        u32 n = box.length() - 28;
        u8* b = box.bytes();
        secret: Data* out = Data.withLength(n);
        if (!ChaChaPoly._open(key._raw(), b, b + 12, n, b + 12 + n,
                              ChaChaPoly._aadBytes(aad), ChaChaPoly._aadLength(aad), out.bytes()))
            return (Data*)0;
        return out;
        }
    }

// XChaCha20-Poly1305: HChaCha20 turns the key and the nonce's first 16 bytes
// into a subkey, and ChaCha20-Poly1305 runs under that subkey with the nonce
// 0,0,0,0 followed by the last 8 bytes.
class XChaChaPoly
    {
    static u32 nonceLength(void) { return 24; }
    static u32 tagLength(void) { return 16; }

    static void _subkey(secret: u8* sub, u8* n12, secret: u8* key, u8* nonce)
        {
        ChaCha20.hchacha(sub, key, nonce);
        for (u32 i = 0; i < 4; i++)
            n12[i] = 0;
        for (u32 i = 0; i < 8; i++)
            n12[4 + i] = nonce[16 + i];
        }

    static Data* sealWithNonce(SymmetricKey* key, Data* nonce, Data* plaintext, Data* aad)
        {
        if (key == (SymmetricKey*)0 || key.length() != 32 || nonce == (Data*)0 || nonce.length() != 24 || plaintext == (Data*)0)
            return (Data*)0;
        secret: u8 sub[32];
        u8 n12[12];
        XChaChaPoly._subkey(&sub[0], &n12[0], key._raw(), nonce.bytes());
        u32 n = plaintext.length();
        Data* out = Data.withLength(n + 16);
        ChaChaPoly._seal(&sub[0], &n12[0], plaintext.bytes(), n,
                         ChaChaPoly._aadBytes(aad), ChaChaPoly._aadLength(aad), out.bytes(), out.bytes() + n);
        return out;
        }

    static secret: Data* openWithNonce(SymmetricKey* key, Data* nonce, Data* box, Data* aad)
        {
        if (key == (SymmetricKey*)0 || key.length() != 32 || nonce == (Data*)0 || nonce.length() != 24
            || box == (Data*)0 || box.length() < 16)
            return (Data*)0;
        secret: u8 sub[32];
        u8 n12[12];
        XChaChaPoly._subkey(&sub[0], &n12[0], key._raw(), nonce.bytes());
        u32 n = box.length() - 16;
        secret: Data* out = Data.withLength(n);
        if (!ChaChaPoly._open(&sub[0], &n12[0], box.bytes(), n, box.bytes() + n,
                              ChaChaPoly._aadBytes(aad), ChaChaPoly._aadLength(aad), out.bytes()))
            return (Data*)0;
        return out;
        }

    // nonce || ciphertext || tag, under a random 24-byte nonce.
    static Data* seal(SymmetricKey* key, Data* plaintext, Data* aad)
        {
        if (key == (SymmetricKey*)0 || key.length() != 32 || plaintext == (Data*)0)
            return (Data*)0;
        u8 nonce[24];
        if (!SecureRandom.fill(&nonce[0], 24))
            return (Data*)0;
        Data* nd = Data.withBytes(&nonce[0], 24);
        Data* body = XChaChaPoly.sealWithNonce(key, nd, plaintext, aad);
        nd.append(body);
        return nd;
        }

    static secret: Data* open(SymmetricKey* key, Data* box, Data* aad)
        {
        if (key == (SymmetricKey*)0 || box == (Data*)0 || box.length() < 40)
            return (Data*)0;
        return XChaChaPoly.openWithNonce(key, box.subdata(0, 24), box.subdataFrom(24), aad);
        }
    }
