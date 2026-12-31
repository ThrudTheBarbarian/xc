# Licensing

Short version:

- **The compiler is GPLv3.** Improve it, and share the improvements.
- **Programs you compile with it are yours.** No obligation of any kind,
  including for commercial and closed-source work.
- **UXKit is LGPLv3.** Build a closed application on it if you like; if you
  change UXKit itself, share that.
- **libXcParser, xcc's parser as a library, carries the same exception.**
  Build a tool on it, open or closed; changes to the parser stay GPL.
- **The Crypto framework is MIT.** Ship it in anything, open or closed, and
  audit or reuse its code without conditions.

The rest of this file says which terms apply to which files, and why.

## The compiler — GPLv3

`compiler/` (the driver, front end, code generators, assemblers, linkers, the
simulators and the self-hosted sources), `tools/` and `apps/`.

See [COPYING](COPYING).

The copyleft is intentional: a fork that improves the compiler should come back
as an improvement to the compiler.

## What you compile — no obligation

Every program xcc builds contains some of xcc's own code. The standard library
(`Stdio`, `Object`, `Array`, `String` …) is compiled into your binary, and so is
the startup and runtime support. There is no shared runtime to link against
instead.

Under a plain GPL that would be contagious: your program would contain GPL'd
code, so your program would have to be GPL. That is not the intent, and it is
not what happens.

Everything under `compiler/support/` (the standard library in
`support/<arch>/lib/`, and the runtime and startup in `support/<arch>/runtime/`)
is GPLv3 **plus the GCC Runtime Library Exception**, the same additional
permission GCC uses for the same reason.

See [compiler/support/COPYING.RUNTIME](compiler/support/COPYING.RUNTIME).

The effect: **compile whatever you want, license it however you want, sell it
if you want.** The exception is what keeps the compiler's GPL out of your work.

It does not let you take the *library sources* into a proprietary project.
Using them as the compiler links them is free; forking them is GPL.

## libXcParser — the same exception

libXcParser is xcc's own lexer, preprocessor and parser as a library, for tools
written in xc. Its files are GPLv3 **plus the GCC Runtime Library Exception**, as
the standard library is, and each says so at its top:

- `compiler/selfhost/xcparser/` (the library's API and its internal helpers)
- `compiler/selfhost/lexer/`, `compiler/selfhost/preproc/` and
  `compiler/selfhost/parser/`
- `compiler/selfhost/defs/TokenTypeDefs.xc`, `compiler/selfhost/defs/NodeDefs.xc`
  and `compiler/selfhost/sema/Types.xc`

So a program that links libXcParser is yours to license as you like, as a program
xcc compiles is. Changes to those files, in the library or in the compiler, are
under GPLv3.

## UXKit — LGPLv3

`frameworks/uxkit/`, the cross-platform GUI toolkit (GEM, Win32, AppKit, GTK,
Web, iOS, Android).

See [frameworks/uxkit/COPYING.LESSER](frameworks/uxkit/COPYING.LESSER), which
applies alongside [frameworks/uxkit/COPYING](frameworks/uxkit/COPYING).

LGPL rather than GPL because a GUI toolkit that forces every application using
it to be open source is a toolkit nobody adopts. Link UXKit into anything,
including closed commercial software, with no obligation on your application.
Modifications to UXKit itself stay free.

## The Crypto framework — MIT

`frameworks/crypto/`, xc's cryptography in one auditable library.

See [frameworks/crypto/LICENSE](frameworks/crypto/LICENSE).

MIT so that any program, open or closed, can ship it, and anyone can check
the code an application runs and reuse it without conditions.

`frameworks/crypto/lib/` (SHA-1, SHA-256, SHA-512, Ed25519 and SecureRandom)
holds the framework's files that the standard library also compiles into
programs, for bundle signing, plugins, IPC and WebSocket. They are MIT like
the rest of the framework, wherever xcc compiles them in.

Its test vectors keep their own terms: Project Wycheproof's are Apache-2.0
(`frameworks/crypto/tests/vectors/wycheproof/LICENSE`), NIST's are in the public
domain, the BLAKE2 authors' and the Argon2 reference implementation's are CC0
1.0 (the latter also Apache-2.0), and those taken from RFCs are reproduced
under the IETF Trust's provisions. They are test data and are not built into
the library.
`frameworks/crypto/tests/vectors/README.md` lists each file's source.

The bitsliced AES (`src/Aes.xc`), the GHASH multiply (`src/AesGcm.xc`) and
the P-256 arithmetic and ECDSA (`src/P256.xc`) follow BearSSL's constant-time
code by Thomas Pornin, which is MIT too; its copyright and permission notice
are kept at the top of each of those files.

## Third-party code, under its own terms

These components come from other projects and are not affected by the terms
above.

| Component | Licence | Where |
| --- | --- | --- |
| **mbedTLS** 4.2.0 (prebuilt `libmbedtls`, `libmbedcrypto`, `libmbedx509`, `libtfpsacrypto`) | Apache-2.0 **OR** GPL-2.0-or-later (dual) | `frameworks/3p/tls/` |
| **pycparser** 3.0 | BSD-3-Clause | `tools/c2xc/vendor/` |
| **FreeBSD msun** (Sun fdlibm): `exp`, `log`, `pow`, `expm1`, `sin`, `cos`, `atan`, `atan2` (`e_rem_pio2`, `k_rem_pio2`), float and double, ported to xc | Sun's permissive notice | `compiler/support/generic/lib/MathDet.xc` |

mbedTLS is redistributed here in binary form, so its licence travels with it in
`frameworks/3p/tls/LICENSE-mbedtls.txt`, with the details in
`NOTICE-mbedtls.md`. The dual licence combines with GPLv3 either way:
Apache-2.0 is one-way compatible with GPLv3, and the GPL-2.0-**or-later** arm
can be taken as GPLv3 directly. Upstream:
<https://github.com/Mbed-TLS/mbedtls>.

pycparser is vendored unmodified with its own `dist-info`, licence included.
Upstream: <https://github.com/eliben/pycparser>.

`MathDet.xc` ports FreeBSD's `e_exp.c`, `e_expf.c`, `e_log.c`, `e_logf.c`,
`e_pow.c`, `e_powf.c`, `s_expm1.c`, `s_expm1f.c`, `s_sinf.c`, `s_cosf.c`,
`k_sinf.c`, `k_cosf.c`, `s_sin.c`, `s_cos.c`, `k_sin.c`, `k_cos.c`,
`e_rem_pio2.c`, `k_rem_pio2.c`, `s_atanf.c`, `e_atan2f.c`, `s_atan.c` and
`e_atan2.c`, which carry Sun Microsystems' notice: permission to use, copy,
modify and distribute is granted provided that the notice is preserved. The
notice is kept at the top of the file. The 2/pi table of the `sin`/`cos`
large-argument reduction is FreeBSD's. Upstream:
<https://github.com/freebsd/freebsd-src/tree/main/lib/msun/src>.

## Contributing

Contributions are accepted under the licence of the file you are changing:
GPLv3 for the compiler, LGPLv3 for UXKit, MIT for the Crypto framework. No
copyright assignment is required.
