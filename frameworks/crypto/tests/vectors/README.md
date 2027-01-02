# Test vectors

Every primitive in the Crypto framework is checked against published vectors.
The files here are those publications, unmodified, or extracted from them by
the script beside them.

| File | Source | Licence |
|---|---|---|
| `rfc8439-appendix-a.json` | RFC 8439, Appendix A (ChaCha20 block and encryption, Poly1305, Poly1305 key generation, ChaCha20-Poly1305), extracted by `extract_rfc8439.py` from <https://www.rfc-editor.org/rfc/rfc8439.txt> | © IETF Trust; reproduced under the IETF Trust Legal Provisions |
| `blake2b-kat.json` | The BLAKE2 authors' known answers, the BLAKE2b entries of `testvectors/blake2-kat.json` at commit `ed1974ea83433eba7b2d95c5dcd9ac33cb847913` of <https://github.com/BLAKE2/BLAKE2>, extracted by `extract_blake2b.py` | CC0 1.0 |
| `blake3-test-vectors.json` | The BLAKE3 team's `test_vectors/test_vectors.json` at commit `5598db50296ffeb363f7fe37e81c99fa5eb35121` of <https://github.com/BLAKE3-team/BLAKE3>, unmodified | CC0 1.0, Apache-2.0, or Apache-2.0 with LLVM exception |
| `argon2.json` | RFC 9106 §5, then cases made with the `argon2` tool of the Argon2 reference implementation (<https://github.com/P-H-C/phc-winner-argon2>, commit `f57e61e19229e23c4445b85494dbf7c07de721cb`), by `gen_argon2.py` | RFC 9106: IETF Trust Legal Provisions; the tool's output: CC0 1.0 or Apache-2.0 |
| `nist-sha.json` | NIST CAVP byte-oriented SHA test vectors (`shabytetestvectors.zip`, SHAVS): every SHA-1, SHA-256 and SHA-512 ShortMsg vector and the first four LongMsg ones, extracted by `extract_nist_sha.py` from <https://csrc.nist.gov/projects/cryptographic-algorithm-validation-program> | US Government work, public domain |
| `acvp-mlkem.json` | NIST ACVP ML-KEM FIPS 203 vectors (`ML-KEM-keyGen-FIPS203` and `ML-KEM-encapDecap-FIPS203`, parameter set ML-KEM-768), extracted by `extract_acvp_mlkem.py` from <https://github.com/usnistgov/ACVP-Server> at commit `3adf0837732eab0f801b387692b2db2166687208` | US Government work, public domain |
| `acvp-sha3.json` | NIST ACVP FIPS 202 vectors (`SHA3-256-2.0`, `SHA3-512-2.0`, `SHAKE-128-FIPS202`, `SHAKE-256-FIPS202`: AFT tests with byte-aligned inputs), extracted by `extract_acvp_sha3.py` from <https://github.com/usnistgov/ACVP-Server> at commit `3adf0837732eab0f801b387692b2db2166687208` | US Government work, public domain |
| `xwing-draft-10.json` | `draft-connolly-cfrg-xwing-kem-10`, Appendix C (three X-Wing test vectors), extracted by `extract_xwing.py` from <https://www.ietf.org/archive/id/draft-connolly-cfrg-xwing-kem-10.txt> | © IETF Trust; reproduced under the IETF Trust Legal Provisions |
| `wycheproof/*.json` | Project Wycheproof, `testvectors_v1/` at commit `cb2308fa39a7451e03405ef4796d62dc9924d82d` of <https://github.com/C2SP/wycheproof> | Apache-2.0, `wycheproof/LICENSE` |

The test programs also carry a few short vectors inline, each citing where it
comes from: RFC 8439 §2.3.2, §2.4.2 and §2.8.2; RFC 7748 §5.2 and §6.1;
RFC 7693 Appendix A; RFC 8032 §7.1 (tests 1 to 3); RFC 6979 A.2.5 (the
P-256 key pair); RFC 6979 A.2.5 (signatures); RFC 4231 §4.2–4.8 (as used);
draft-irtf-cfrg-xchacha-03 §2.2.1; FIPS 197 Appendix C (C.1 to C.3); and the
FIPS 202 examples for the empty string and "abc" (SHA3-256, SHA3-512,
SHAKE128 and SHAKE256).

To refresh the Wycheproof files, fetch the same paths at a newer commit and
update the commit above.

The ECVRF inline vectors come from RFC 9381 Appendix B.3 and B.4 (both
Ed25519 suites).
