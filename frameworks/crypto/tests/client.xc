// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// client.xc — a program that links libCrypto rather than importing its
// sources: keys agree, and what one side seals the other opens.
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
    Stdio.printf("%s\n", ok ? "client ok" : "client FAILED");
    return ok ? 0 : 1;
    }
