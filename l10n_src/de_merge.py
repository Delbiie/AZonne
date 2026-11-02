#!/usr/bin/env python3
"""Builds l10n_src/de_base.json from the l10n_src/de/*.txt translation
sheets (key = "json value", one per line) and checks it against en.json:
every key present, every {placeholder} kept."""
import json, os, re, glob, collections, sys
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
en = json.load(open(os.path.join(root, 'assets/translations/en.json')), object_pairs_hook=collections.OrderedDict)
de = collections.OrderedDict()
for f in sorted(glob.glob(os.path.join(root, 'l10n_src/de/*.txt'))):
    for n, line in enumerate(open(f, encoding='utf-8'), 1):
        line = line.rstrip('\n')
        if not line.strip() or line.startswith('#'):
            continue
        k, _, v = line.partition(' = ')
        try:
            de[k.strip()] = json.loads(v)
        except Exception as e:
            sys.exit(f'{f}:{n}: {e}')
ph = re.compile(r'\{[a-zA-Z_]*\}')
problems = []
def flat(v):
    return ' '.join(v.values()) if isinstance(v, dict) else v
for k, v in en.items():
    if k not in de:
        continue
    a = sorted(set(ph.findall(flat(v)))); b = sorted(set(ph.findall(flat(de[k]))))
    if a != b:
        problems.append(f'{k}: {a} vs {b}')
extra = [k for k in de if k not in en]
json.dump(de, open(os.path.join(root, 'l10n_src/de_base.json'), 'w'), ensure_ascii=False, indent=1)
print(f'de_base={len(de)} missing={len([k for k in en if k not in de])} extra={extra} placeholder_issues={problems}')
