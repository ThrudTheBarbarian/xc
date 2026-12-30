#!/usr/bin/env python3
r"""gen-tokenizer-unicode.py -- write support/generic/lib/TokenizerUnicode.xc.

    tools/gen-tokenizer-unicode.py UCD16 UCD9 > support/generic/lib/TokenizerUnicode.xc

UCD16 and UCD9 are directories holding the Unicode Character Database files
of versions 16.0.0 and 9.0.0, from https://www.unicode.org/Public/<v>/ucd/:

    UCD16: UnicodeData.txt PropList.txt DerivedCoreProperties.txt
    UCD9:  UnicodeData.txt CompositionExclusions.txt

The two versions are the ones the Hugging Face tokenizers package (0.23) uses:
its regular expressions (Oniguruma, and the regex crate for single_word)
classify characters by Unicode 16.0, and its NFC normaliser composes by
Unicode 9.0. Matching both is what makes Tokenizer.xc give the package's ids
for every string.

Three tables, each a string of printable characters:

  _tok_cat_table  the character class of every code point 0..10FFFF, as
                  runs ((length - 1) << 8 | value): the low four bits of
                  value are the class, 0 other, 1 letter (L), 2 mark (M),
                  3 number (N), 4 white space (White_Space), plus 8 for a
                  word character (Alphabetic, M, Nd, Pc or Join_Control:
                  the \w of the regex crate, which single_word added tokens
                  use); the high four bits are a letter's general category
                  as the o200k Split expression asks for it: 1 Lu, 2 Ll,
                  3 Lt, 4 Lm, 5 Lo (0 for every other class).
  _tok_ccc_table  canonical combining classes (9.0), as runs: length - 1,
                  class.
  _tok_dec_table  canonical decompositions (9.0), one level, in code point
                  order: (cp - previous cp) << 2 | (parts - 1) << 1 |
                  composes, then the first part as a zigzag difference from
                  cp, then the second part. `composes` marks a primary
                  composite: two parts, not excluded, and neither the
                  character nor its first part a non-starter.

Each number is written in 5-bit groups, least significant first, one
character per group from the base64 alphabet; 32 is added to a group that
has more groups after it.
"""
import os, sys

ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"


def read_unicode_data(d):
    cat, ccc, dec = {}, {}, {}
    first = None
    for line in open(os.path.join(d, "UnicodeData.txt"), encoding="utf-8"):
        f = line.split(";")
        cp = int(f[0], 16)
        if f[1].endswith("First>"):
            first = cp
            continue
        if f[1].endswith("Last>"):
            for c in range(first, cp + 1):
                cat[c] = f[2]
            continue
        cat[cp] = f[2]
        if int(f[3]):
            ccc[cp] = int(f[3])
        if f[5] and not f[5].startswith("<"):
            dec[cp] = [int(x, 16) for x in f[5].split()]
    return cat, ccc, dec


def read_property(path, name):
    s = set()
    for line in open(path, encoding="utf-8"):
        line = line.split("#")[0].strip()
        if not line:
            continue
        f = [x.strip() for x in line.split(";")]
        if f[1] != name:
            continue
        if ".." in f[0]:
            a, b = f[0].split("..")
            s.update(range(int(a, 16), int(b, 16) + 1))
        else:
            s.add(int(f[0], 16))
    return s


def read_exclusions(path):
    s = set()
    for line in open(path, encoding="utf-8"):
        line = line.split("#")[0].strip()
        if line:
            s.add(int(line, 16))
    return s


def varint(v, out):
    assert v >= 0
    while True:
        g = v & 31
        v >>= 5
        if v:
            out.append(ALPHABET[g | 32])
        else:
            out.append(ALPHABET[g])
            return


def zigzag(v):
    return v * 2 if v >= 0 else -v * 2 - 1


def literal(name, chars, comment):
    s = "".join(chars)
    lines = ["// " + comment, "u8* %s(void)" % name, "    {", "    return"]
    for i in range(0, len(s), 96):
        lines.append('        "%s"' % s[i:i + 96])
    lines[-1] += ";"
    lines.append("    }")
    return "\n".join(lines) + "\n"


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    u16, u9 = sys.argv[1], sys.argv[2]
    cat16, _, _ = read_unicode_data(u16)
    ws = read_property(os.path.join(u16, "PropList.txt"), "White_Space")
    alpha = read_property(os.path.join(u16, "DerivedCoreProperties.txt"), "Alphabetic")
    _, ccc9, dec9 = read_unicode_data(u9)
    excl = read_exclusions(os.path.join(u9, "CompositionExclusions.txt"))

    cls = []
    for c in range(0x110000):
        g = cat16.get(c, "Cn")
        if c in ws:
            v = 4
        elif g[0] == "L":
            v = 1
        elif g[0] == "M":
            v = 2
        elif g[0] == "N":
            v = 3
        else:
            v = 0
        # A word character as the regex crate's Unicode \w has it.
        if c in alpha or g[0] == "M" or g == "Nd" or g == "Pc" or c in (0x200C, 0x200D):
            v |= 8
        # A letter's general category, for \p{Lu} and the rest.
        v |= {"Lu": 1, "Ll": 2, "Lt": 3, "Lm": 4, "Lo": 5}.get(g, 0) << 4
        cls.append(v)

    cat_out, n_cat = [], 0
    i = 0
    while i < 0x110000:
        j = i
        while j < 0x110000 and cls[j] == cls[i]:
            j += 1
        varint(((j - i - 1) << 8) | cls[i], cat_out)
        n_cat += 1
        i = j

    ccc_out, n_ccc = [], 0
    i = 0
    while i < 0x110000:
        v = ccc9.get(i, 0)
        j = i
        while j < 0x110000 and ccc9.get(j, 0) == v:
            j += 1
        varint(j - i - 1, ccc_out)
        varint(v, ccc_out)
        n_ccc += 1
        i = j

    dec_out, prev, n_comp = [], 0, 0
    for cp in sorted(dec9):
        parts = dec9[cp]
        composes = (len(parts) == 2 and cp not in excl
                    and ccc9.get(cp, 0) == 0 and ccc9.get(parts[0], 0) == 0)
        n_comp += composes
        varint(((cp - prev) << 2) | ((len(parts) - 1) << 1) | int(composes), dec_out)
        varint(zigzag(parts[0] - cp), dec_out)
        if len(parts) == 2:
            varint(parts[1], dec_out)
        prev = cp

    out = []
    out.append("""// xcc runtime library.
//
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
//
// This file is part of the xcc runtime library: the code that is combined
// with a program when xcc compiles it. It is free software; you can
// redistribute it and/or modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation, either version 3 of
// the License, or (at your option) any later version.
//
// Under Section 7 of GPL version 3, you are granted additional permissions
// described in the GCC Runtime Library Exception, version 3.1, as published
// by the Free Software Foundation -- see COPYING.RUNTIME in this directory's
// parent.
//
// The effect of that exception is the point: a program compiled by xcc
// contains parts of this file, and the exception is what leaves that program
// under whatever licence its author chooses, including a proprietary one.
//
// This file is distributed in the hope that it will be useful, but WITHOUT
// ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
// FITNESS FOR A PARTICULAR PURPOSE.

// TokenizerUnicode.xc -- the Unicode tables Tokenizer.xc reads.
// ===========================================================================
//
// GENERATED by compiler/tools/gen-tokenizer-unicode.py from the Unicode
// Character Database 16.0.0 (classes) and 9.0.0 (normalisation): do not edit.
// The script's comment describes the encoding. Tokenizer.xc decodes the
// tables once, into two-level lookup tables, the first time it needs them.
//
// Classes are Unicode 16.0, as the tokenizers package's regular expressions
// see them; NFC is Unicode 9.0, as its normaliser composes.

""")
    out.append("#define _TOK_CAT_RUNS %d\n" % n_cat)
    out.append("#define _TOK_CCC_RUNS %d\n" % n_ccc)
    out.append("#define _TOK_DEC_COUNT %d\n" % len(dec9))
    out.append("#define _TOK_COMP_COUNT %d\n\n" % n_comp)
    out.append(literal("_tok_cat_table", cat_out, "Classes of 0..10FFFF, %d runs." % n_cat))
    out.append("\n")
    out.append(literal("_tok_ccc_table", ccc_out, "Canonical combining classes, %d runs." % n_ccc))
    out.append("\n")
    out.append(literal("_tok_dec_table", dec_out,
                       "Canonical decompositions, %d (%d primary composites)." % (len(dec9), n_comp)))
    sys.stdout.write("".join(out))


if __name__ == "__main__":
    main()
