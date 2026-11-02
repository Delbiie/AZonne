#!/usr/bin/env python3
"""Lists user-facing English string literals in the given Dart files
(line: literal), skipping imports, keys, logs and tr() calls."""
import re, sys
lit = re.compile(r"""(?<![\w$])'((?:[^'\\\n]|\\.)*)'""")
skip_line = re.compile(r"^\s*(import|export|part|//|debugPrint|log\(|print\()|Logger|developer\.log|RegExp\(|prefs\.|getString|setString|ValueKey|Key\(|'pro\.|assert")
for f in sys.argv[1:]:
    for n, line in enumerate(open(f, encoding='utf-8'), 1):
        if skip_line.search(line):
            continue
        for m in lit.finditer(line):
            s = m.group(1)
            if not re.search(r'[A-Za-z]{2,}', s):
                continue
            if not re.match(r"^[A-Z0-9“\"$({]", s) and ' ' not in s:
                continue
            if re.match(r'^[a-z0-9_.:/-]+$', s) or s.startswith(('http', 'assets/', 'package:', 'application/')):
                continue
            pre = line[:m.start()]
            if re.search(r"tr\(\s*$|tr\('$|plural\(\s*$|\[\s*$|==\s*$|case\s*$", pre):
                continue
            print(f'{f}:{n}: {s}')
