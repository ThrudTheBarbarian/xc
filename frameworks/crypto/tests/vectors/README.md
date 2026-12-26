# Test vectors

Every primitive in the Crypto framework is checked against published vectors.
The files here are those publications, unmodified, or extracted from them by
the script beside them.

| File | Source | Licence |
|---|---|---|
| `rfc8439-appendix-a.json` | RFC 8439, Appendix A (ChaCha20 block and encryption, Poly1305, Poly1305 key generation, ChaCha20-Poly1305), extracted by `extract_rfc8439.py` from <https://www.rfc-editor.org/rfc/rfc8439.txt> | © IETF Trust; reproduced under the IETF Trust Legal Provisions |
| `wycheproof/*.json` | Project Wycheproof, `testvectors_v1/` at commit `cb2308fa39a7451e03405ef4796d62dc9924d82d` of <https://github.com/C2SP/wycheproof> | Apache-2.0, `wycheproof/LICENSE` |

The test programs also carry a few short vectors inline, each citing where it
comes from: RFC 8439 §2.3.2, §2.4.2 and §2.8.2; RFC 7748 §5.2 and §6.1; and
draft-irtf-cfrg-xchacha-03 §2.2.1.

To refresh the Wycheproof files, fetch the same paths at a newer commit and
update the commit above.
