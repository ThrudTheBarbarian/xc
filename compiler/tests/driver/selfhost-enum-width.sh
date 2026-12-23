#!/bin/bash
# selfhost-enum-width.sh — no enum in the self-hosted compiler's own sources
# has a member past 255. A compiler before #1874's fix makes every enum
# member a u8 constant, and the CI seed that builds the self-hosted compiler
# may be such a one: a member past 255 then wraps silently in the built
# compiler (#1879: X86Mnemonic's 255th-260th members encoded as other
# instructions). Numbers past 255 go in #defines instead (X86AsmDefs.xc).
# Retire this once the seed has the fix.
#
#   bash tests/driver/selfhost-enum-width.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
python3 - selfhost <<'PY'
import re, sys, glob
bad = []
for f in sorted(glob.glob(sys.argv[1] + '/**/*.xc', recursive=True)):
    s = open(f, errors='ignore').read()
    s = re.sub(r'//[^\n]*', '', s)
    for m in re.finditer(r'\benum\s+(\w*)\s*=?\s*\{(.*?)\}', s, re.S):
        n = 0; hi = 0; who = ''
        for item in m.group(2).split(','):
            item = item.strip()
            mm = re.match(r'(\w+)\s*(?:=\s*(\$?[0-9A-Fa-fx_]+))?', item)
            if not mm:
                continue
            if mm.group(2):
                v = mm.group(2).replace('_', '')
                n = int(v[1:], 16) if v.startswith('$') else int(v, 0)
            if n > hi:
                hi, who = n, mm.group(1)
            n += 1
        if hi > 255:
            bad.append('%s: enum %s reaches %d (%s)' % (f, m.group(1) or '-', hi, who))
for b in bad:
    print('FAIL ' + b)
print('selfhost-enum-width: ' + ('FAILED' if bad else 'ok'))
sys.exit(1 if bad else 0)
PY
