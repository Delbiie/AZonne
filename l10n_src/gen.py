#!/usr/bin/env python3
"""Merges l10n_src/pro.json (Pro strings, {key: {en, de}}) into
assets/translations/{en,de}.json and regenerates lib/translations/*.g.dart
in easy_localization's codegen format. Run from the repo root."""
import json, os, collections, subprocess
subprocess.run(['python3', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'de_merge.py')], check=True)
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
T = os.path.join(root, 'assets', 'translations')
pro = json.load(open(os.path.join(root, 'l10n_src', 'pro.json')), object_pairs_hook=collections.OrderedDict)
langs = ['en', 'hi', 'es', 'ar', 'de']
data = {}
for l in langs:
    p = os.path.join(T, l + '.json')
    data[l] = json.load(open(p), object_pairs_hook=collections.OrderedDict) if os.path.exists(p) else collections.OrderedDict()
base_de = os.path.join(root, 'l10n_src', 'de_base.json')
if os.path.exists(base_de):
    for k, v in json.load(open(base_de), object_pairs_hook=collections.OrderedDict).items():
        data['de'][k] = v
for k, v in pro.items():
    data['en'][k] = v['en']
    if 'de' in v:
        data['de'][k] = v['de']
data['de'] = collections.OrderedDict((k, data['de'][k]) for k in data['en'] if k in data['de'])
# Other locales get English for Pro keys they lack, in en key order.
for l in ('hi', 'es', 'ar'):
    for k, v in pro.items():
        data[l].setdefault(k, v.get(l, v['en']))
    data[l] = collections.OrderedDict((k, data[l][k]) for k in data['en'] if k in data[l])
for l in ('en', 'de', 'hi', 'es', 'ar'):
    with open(os.path.join(T, l + '.json'), 'w') as f:
        json.dump(data[l], f, ensure_ascii=False, indent=2)
        f.write('\n')
def dart_str(s):
    return json.dumps(s, ensure_ascii=False).replace('$', '\\$')
def dart_val(v, ind):
    if isinstance(v, dict):
        pad = '  ' * (ind + 1)
        items = ',\n'.join(f'{pad}{dart_str(k)}: {dart_val(x, ind + 1)}' for k, x in v.items())
        return '{\n' + items + '\n' + '  ' * ind + '}'
    return dart_str(v)
out = ['// DO NOT EDIT. This is code generated via package:easy_localization/generate.dart', '',
       '// ignore_for_file: prefer_single_quotes, avoid_renaming_method_parameters, constant_identifier_names', '',
       "import 'dart:ui';", '', "import 'package:easy_localization/easy_localization.dart' show AssetLoader;", '',
       'class CodegenLoader extends AssetLoader {', '  const CodegenLoader();', '', '  @override',
       '  Future<Map<String, dynamic>?> load(String path, Locale locale) {',
       '    return Future.value(mapLocales[locale.toString()]);', '  }', '']
for l in langs:
    out.append(f'  static const Map<String, dynamic> _{l} = ' + dart_val(data[l], 1) + ';')
out.append('  static const Map<String, Map<String, dynamic>> mapLocales = {')
out.append(',\n'.join(f'    "{l}": _{l}' for l in langs))
out.append('  };')
out.append('}')
open(os.path.join(root, 'lib', 'translations', 'codegen_loader.g.dart'), 'w').write('\n'.join(out) + '\n')
keys = ['// DO NOT EDIT. This is code generated via package:easy_localization/generate.dart', '',
        '// ignore_for_file: constant_identifier_names', '', 'abstract class  LocaleKeys {']
def walk(d, prefix=''):
    for k, v in d.items():
        name = (prefix + k)
        ident = name.replace('.', '_')
        if isinstance(v, dict):
            walk(v, name + '.')
        if ident.isidentifier():
            keys.append(f"  static const {ident} = '{name}';")
walk(data['en'])
keys.append('')
keys.append('}')
open(os.path.join(root, 'lib', 'translations', 'locale_keys.g.dart'), 'w').write('\n'.join(keys) + '\n')
missing = [k for k in data['en'] if k not in data['de']]
print(f"en={len(data['en'])} de={len(data['de'])} missing_de={len(missing)}")
