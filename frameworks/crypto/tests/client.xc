// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// client.xc — a program that links libCrypto rather than importing its
// sources: keys agree, what one side seals the other opens, and BLAKE3
// hashes the empty input to its published value.
#use <Crypto>
#import "Stdio.xc"

i32 main(void)
    {
    X25519PrivateKey* a = X25519PrivateKey.generate();
    X25519PrivateKey* b = X25519PrivateKey.generate();
    secret: Data* sa = a.agree(b.publicKey());
    secret: Data* sb = b.agree(a.publicKey());
    SymmetricKey* ka = SymmetricKey.withSecret(sa);
    SymmetricKey* kb = SymmetricKey.withSecret(sb);
    Data* msg = Data.withString(String.withCString("hello"));
    Data* box = XChaChaPoly.seal(ka, msg, (Data*)0);
    Data* back = XChaChaPoly.open(kb, box, (Data*)0);
    // The check's result is meant to be seen: declassify it.
    bool ok = declassify(back != (Data*)0 && back.length() == msg.length()
                         && Memory.equal((pointer)back.bytes(), (pointer)msg.bytes(), (u64)msg.length()));
    // BLAKE3 of no input (the first of the BLAKE3 team's test vectors).
    u8 want[32] = { 0xaf, 0x13, 0x49, 0xb9, 0xf5, 0xf9, 0xa1, 0xa6, 0xa0, 0x40, 0x4d, 0xea, 0x36, 0xdc, 0xc9, 0x49,
                    0x9b, 0xcb, 0x25, 0xc9, 0xad, 0xc1, 0x12, 0xb7, 0xcc, 0x9a, 0x93, 0xca, 0xe4, 0x1f, 0x32, 0x62 };
    Data* h = Blake3.hash(msg.bytes(), (u32)0);
    ok = ok && h.length() == 32 && Memory.equal((pointer)h.bytes(), (pointer)&want[0], (u64)32);
    Stdio.printf("%s\n", ok ? "client ok" : "client FAILED");
    return ok ? 0 : 1;
    }
