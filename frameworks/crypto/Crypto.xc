// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// Crypto.xc — the Crypto framework's umbrella. `--emit-lib` builds libCrypto
// from this file, and `#use <Crypto>` in a program imports what it lists.
// Built with -I src.
#import "ChaCha20.xc"
#import "Poly1305.xc"
#import "ChaChaPoly.xc"
#import "Field25519.xc"
#import "X25519.xc"
#import "Keys.xc"
#import "Blake2b.xc"
#import "Argon2.xc"

// The framework's version: libCrypto's interface carries it, so a program can
// check it with #if.
#define CRYPTO_MAJOR 0
#define CRYPTO_MINOR 1

// A class named for the library, as #use expects; it has nothing of its own yet.
class Crypto
    {
    static u32 major(void) { return CRYPTO_MAJOR; }
    static u32 minor(void) { return CRYPTO_MINOR; }
    }
