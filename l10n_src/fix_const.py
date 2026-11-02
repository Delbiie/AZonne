#!/usr/bin/env python3
"""Runs flutter analyze and removes the nearest `const` before each
const-evaluation error (from tx() inside a const expression). Repeats until
none are left. Top-level/static `const x =` becomes `final x =`."""
import re, subprocess, sys
CODES = ('const_eval_method_invocation', 'const_with_non_constant_argument', 'non_constant_list_element',
         'invalid_constant', 'non_constant_map_value', 'non_constant_default_value', 'const_initialized_with_non_constant_value',
         'non_constant_map_element', 'non_constant_set_element', 'const_constructor_param_type_mismatch', 'const_eval_type_bool_num_string')
for round_ in range(12):
    out = subprocess.run(['flutter', 'analyze', '--no-pub'], capture_output=True, text=True).stdout
    errs = []
    for line in out.splitlines():
        m = re.search(r'error • .* • (lib/[^:]+):(\d+):(\d+) • (\w+)', line)
        if m and m.group(4) in CODES:
            errs.append((m.group(1), int(m.group(2)), int(m.group(3))))
    if not errs:
        print('clean after', round_); break
    byfile = {}
    for f, l, c in errs: byfile.setdefault(f, []).append((l, c))
    fixed = 0
    for f, locs in byfile.items():
        src = open(f).read()
        lines = src.split('\n')
        offs = [0]
        for ln in lines: offs.append(offs[-1] + len(ln) + 1)
        targets = set()
        def span_end(t):
            # end of the expression the const at t starts
            i = t + 5; n = len(src)
            while i < n and src[i] not in '([{;,)': 
                if src[i] == '<':
                    d = 0
                    while i < n:
                        if src[i] == '<': d += 1
                        elif src[i] == '>':
                            d -= 1
                            if d == 0: break
                        i += 1
                i += 1
            if i >= n or src[i] not in '([{': return t
            pairs = {'(': ')', '[': ']', '{': '}'}
            stack = [pairs[src[i]]]; i += 1
            while i < n and stack:
                ch = src[i]
                if ch in '\'"':
                    q = ch; i += 1
                    while i < n and src[i] != q:
                        if src[i] == '\\': i += 1
                        i += 1
                elif ch in pairs: stack.append(pairs[ch])
                elif stack and ch == stack[-1]: stack.pop()
                i += 1
            return i
        for l, c in locs:
            pos = offs[l-1] + c - 1
            for m in reversed(list(re.finditer(r'\bconst\b', src[:pos]))):
                after = src[m.start()+5:m.start()+80]
                decl = re.match(r'\s+[\w<>?, ]*\s*\w+\s*=', after) and not re.match(r'\s+\w+\s*\(', after)
                if decl or span_end(m.start()) > pos:
                    targets.add(m.start()); break
        for t in sorted(targets, reverse=True):
            after = src[t+5:t+80]
            if re.match(r'\s+[\w<>?, ]*\s*\w+\s*=', after) and not re.match(r'\s+\w+\s*\(', after):
                src = src[:t] + 'final' + src[t+5:]
            else:
                src = src[:t] + src[t+6:] if src[t+5:t+6] == ' ' else src[:t] + src[t+5:]
            fixed += 1
        open(f, 'w').write(src)
    print('round', round_, 'errors', len(errs), 'fixed', fixed)
