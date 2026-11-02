#!/usr/bin/env python3
"""Wraps English UI literals in tx(...) in Dart files.
  wrap.py [--dry] file...
A real Dart scanner: single/double-quoted literals with nested ${...}
(including quotes inside), raw and triple-quoted strings left alone,
comments skipped. Adjacent literals (implicit concatenation) become one
tx(). Interpolations become positional args: 'In use: ${f(x)}' ->
tx('In use: {0}', [f(x)]). SKIP lists original line numbers to leave."""
import re, sys, os
SKIP = {
    'lib/mobile/screens/episode_screen.dart': {'Director', 'Writer', 'Screenplay', 'Teleplay', 'Story'},
    'lib/screens/common/offline_player_screen.dart': {'Auto'},
    'lib/catalog/discover_query.dart': {'US'},
    'lib/screens/common/player.dart': {'{0} · OpenSubtitles'},
    'lib/mobile/widgets/details_parts.dart': {'IMDb', 'Instagram', 'Facebook'},
}
args = [a for a in sys.argv[1:] if a != '--dry']
dry = '--dry' in sys.argv

def scan(src):
    """Yields (start, end, quote, body) for every non-raw, single-line-quote literal."""
    i, n = 0, len(src)
    out = []
    while i < n:
        c = src[i]
        if src.startswith('//', i):
            j = src.find('\n', i); i = n if j < 0 else j; continue
        if src.startswith('/*', i):
            j = src.find('*/', i); i = n if j < 0 else j + 2; continue
        if c in '\'"':
            raw = i > 0 and src[i-1] == 'r' and (i < 2 or not (src[i-2].isalnum() or src[i-2] == '_'))
            if src.startswith(c * 3, i):
                j = src.find(c * 3, i + 3); i = n if j < 0 else j + 3; continue
            j = end_of_literal(src, i + 1, c, raw)
            if not raw:
                out.append((i, j, c, src[i+1:j-1]))
            i = j; continue
        i += 1
    return out

def end_of_literal(src, i, q, raw=False):
    n = len(src)
    while i < n:
        c = src[i]
        if c == '\\' and not raw:
            i += 2; continue
        if c == '$' and not raw and i + 1 < n and src[i+1] == '{':
            i = end_of_interp(src, i + 2); continue
        if c == q:
            return i + 1
        if c == '\n':
            return i
        i += 1
    return n

def end_of_interp(src, i):
    depth, n = 1, len(src)
    while i < n and depth:
        c = src[i]
        if c in '\'"':
            i = end_of_literal(src, i + 1, c); continue
        if c == '{': depth += 1
        elif c == '}': depth -= 1
        i += 1
    return i

def interp(body):
    out, exprs, i = '', [], 0
    while i < len(body):
        c = body[i]
        if c == '\\' and i + 1 < len(body):
            out += body[i:i+2]; i += 2; continue
        if c == '$' and i + 1 < len(body):
            if body[i+1] == '{':
                j = end_of_interp(body, i + 2)
                exprs.append(body[i+2:j-1]); out += '{%d}' % (len(exprs) - 1); i = j; continue
            m = re.match(r'[A-Za-z_]\w*', body[i+1:])
            if m:
                exprs.append(m.group(0)); out += '{%d}' % (len(exprs) - 1); i += 1 + len(m.group(0)); continue
        out += c; i += 1
    return out, exprs

def is_ui(t):
    plain = re.sub(r'\{\d+\}', '', t)
    if not re.search(r'[A-Za-z]{2,}', plain): return False
    if t.startswith(('http', 'assets/', 'package:', 'application/', '[', '{ "', '#', 'pro.', 'bt:')): return False
    if re.match(r'^\{\d+\}[^ ]*/', t) or re.match(r'^\{\d+\}-', t): return False
    if re.match(r'^[a-z0-9_.:/\-]+$', t): return False
    if re.match(r'^[A-Z][a-z]+[A-Z]\w*$', t) or re.match(r'^[A-Z0-9_]+_[A-Z0-9_]+$', t): return False
    if re.search(r'\w=\{\d+\}|\w=\w', t): return False
    if not re.match(r"^[A-Z0-9“\"({€+·•#–⇣ ]", t) and ' ' not in t: return False
    return True

BAD_PRE = re.compile(r"(\bcase|==|!=|\bstartsWith\(|\bcontains\(|\bendsWith\(|\bsplit\(|\bjoin\(|\breplaceAll\(|\bgetString\(|\bsetString\(|\bValueKey<String>\(|\bKey\(|\bdebugPrint\(|\blog\(|\bprint\(|\bRegExp\(|\btr\(|\btx\(|\bplural\(|\bfontFamily:|\bfamily:|\bimport|\bexport|\bpart|\bthrow\s|Exception\()\s*$")
LOG_LINE = re.compile(r"debugPrint|developer\.log|_log\(|\blog\(|print\(|Logger")

for f in args:
    src = open(f, encoding='utf-8').read()
    lits = scan(src)
    groups, cur = [], []
    for lit in lits:
        if cur and src[cur[-1][1]:lit[0]].strip() == '':
            cur.append(lit)
        else:
            if cur: groups.append(cur)
            cur = [lit]
    if cur: groups.append(cur)
    edits, found = [], []
    for g in groups:
        start, end = g[0][0], g[-1][1]
        line_start = src.rfind('\n', 0, start) + 1
        line_end = src.find('\n', start)
        line = src[line_start:line_end]
        pre = src[line_start:start]
        if LOG_LINE.search(line) or BAD_PRE.search(pre): continue
        # look back further (previous line) for a log/call context
        prev = src[src.rfind('\n', 0, max(line_start - 1, 0)) + 1:line_start]
        if pre.strip() == '' and (LOG_LINE.search(prev) or BAD_PRE.search(prev.rstrip())): continue
        body = ''.join(x[3] if x[2] == "'" else x[3].replace("'", "\\'").replace('\\"', '"') for x in g)
        t, ex = interp(body)
        if not is_ui(t) or t in SKIP.get(f, ()): continue
        lineno = src.count('\n', 0, start) + 1
        found.append((lineno, t))
        edits.append((start, end, "tx('%s'%s)" % (t, (', [' + ', '.join(ex) + ']') if ex else '')))
    for s, e, r in reversed(edits):
        src = src[:s] + r + src[e:]
    for ln, t in found: print(f'{f}:{ln}: {t}')
    if not dry and edits:
        if 'l10n/tx.dart' not in src:
            rel = os.path.relpath(os.path.join('lib', 'l10n', 'tx.dart'), os.path.dirname(f))
            src = re.sub(r"^(import [^\n]+\n)", lambda m: m.group(1) + f"import '{rel}';\n", src, count=1, flags=re.M)
        open(f, 'w', encoding='utf-8').write(src)
