"""Import pinned Airwindows PCM algorithms and DaisySP source, without plugin SDKs."""

import argparse
import json
import re
import shutil
import subprocess
from pathlib import Path

PACKAGE = Path(__file__).resolve().parents[1]
VENDOR = PACKAGE / 'native' / 'catalog' / 'vendor'
AIRWINDOWS = '6d87013e5091dbc907af7d62ab9451c0afb44b6e'
DAISYSP = '2c72eaf9eac5fc0dca1919d65d606da907832618'


def source(path):
    return path.read_bytes().decode('utf-8', errors='replace').replace('\r\n', '\n')


def check_revision(path, revision):
    head = subprocess.check_output(['git', '-C', str(path), 'rev-parse', 'HEAD'], text=True).strip()
    if head != revision:
        raise ValueError(f'{path}: expected {revision}, got {head}')


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding='utf-8', newline='\n')


def without_double_processor(text):
    # Keep helpers outside the function. The player exchanges Float32 PCM.
    match = re.search(r'\bvoid\s+\w+::processDoubleReplacing\s*\([^)]*\)\s*\{', text)
    if match is None:
        return text
    depth = 1
    for token in re.finditer(r'//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|[{}]', text[match.end():]):
        depth += (token[0] == '{') - (token[0] == '}')
        if depth == 0:
            return text[:match.start()] + text[match.end() + token.end():]
    raise ValueError('Unclosed processDoubleReplacing')


def in_namespace(paths, symbol):
    parts = []
    guards = re.findall(r'^\s*#\s*define\s+(__\w+_?[hH]_*?)\s*$', source(paths[0]), re.M)
    for path in paths:
        text = source(path)
        # The host provides the common headers and the original plugin's files
        # are concatenated in dependency order in a private namespace.
        for header in re.findall(r'^\s*#\s*include\s+[<"]([^>"]+)[>"]', text, re.M):
            if header not in {'audioeffectx.h', 'AUEffectBase.h', 'AUDebugDispatcher.h',
                              'math.h', 'set', 'string'} and not (path.parent / header).is_file():
                raise ValueError(f'{path}: unsupported include {header}')
        text = re.sub(r'^[ \t]*#\s*include[^\n]*\n', '', text, flags=re.M)
        text = re.sub(r'^.*\bprocessDoubleReplacing\b[^;\n]*;[^\n]*$', '', text, flags=re.M) \
            if path.suffix == '.h' else without_double_processor(text)
        text = re.sub(r'std::set\s*<\s*std::string\s*>', 'UnusedCapabilities', text)
        text = re.sub(r'\bthrow\s*;', 'return;', text)
        for guard in guards:
            text = re.sub(r'\b' + guard + r'\b', f'BLOOMEE_{symbol}_{guard}', text)
        parts.append('\n'.join(line.rstrip() for line in text.strip().splitlines()))
    return '\n\n'.join(parts)


def airwindows(path):
    linux = path / 'plugins' / 'LinuxVST' / 'src'
    vst = sorted((sub for sub in linux.iterdir() if sub.is_dir()), key=lambda sub: sub.name.lower())
    # WinVST's extra NC-17 folder contains the already-present NCSeventeen.
    au_only = sorted((sub for sub in (path / 'plugins' / 'MacAU').iterdir()
                      if sub.is_dir() and sub.name.lower() not in {item.name.lower() for item in vst}
                      and sub.name != 'NC-17'), key=lambda sub: sub.name.lower())
    if len(vst) != 540 or len(au_only) != 27:
        raise ValueError(f'Unexpected snapshot coverage: {len(vst)} VST, {len(au_only)} AU')

    overview = source(path / 'Airwindopedia.txt').split('############', 1)[0]
    categories = {}
    for group, names in re.findall(r'^([\w -]+): (.+)$', overview, re.M):
        for name in re.split(r',\s*|\.\s+', names):
            categories.setdefault(name.replace(' ', '').lower(), group)
    summaries = {}
    for line in source(path / 'what.txt').splitlines():
        if match := re.match(r'^(\S+) (.+?)\[coll=', line):
            summaries[match[1].lower()] = match[2].strip()

    units, entries, metadata = [], [], {}
    for folder, host in [(sub, 'vst') for sub in vst] + [(sub, 'au') for sub in au_only]:
        name = folder.name
        key = name.lower()
        if not re.fullmatch('[a-z0-9]+', key):
            raise ValueError(f'Invalid effect id: {name}')
        header, = [item for item in folder.glob('*.h') if not item.name.endswith('Version.h')]
        impl = folder / (header.stem + '.cpp')
        if host == 'vst':
            inputs = [header, impl, folder / (header.stem + 'Proc.cpp')]
            prefix = ''
            base = 'AudioEffectX'
        else:
            inputs = [header, impl]
            version, = folder.glob('*Version.h')
            constants = sorted(set(re.findall(r'#define\s+(k\w+Version)\s+\S+', source(version))))
            prefix = ''.join(f'constexpr int {constant} = 1;\n' for constant in constants)
            base = 'AUEffectBase'
        cls = re.search(r'\bclass\s+(\w+)\s*:\s*public\s+' + base, source(header))[1]
        symbol = f'air_{key}'
        body = in_namespace(inputs, symbol)
        macros = re.findall(r'^[ \t]*#\s*define\s+(\w+)', body, re.M)
        cleanup = ''.join(f'#undef {macro}\n' for macro in sorted(set(macros))
                          if not macro.startswith('M_'))
        units.append(f'namespace {symbol} {{\n{prefix}{body}\n}}\n{cleanup}'
                     f'Effect* make_{symbol}(float rate) {{ return make_{host}<{symbol}::{cls}>(rate); }}\n')
        entries.append((f'airwindows.{key}', f'make_{symbol}'))
        # Fall back to the equivalent stereo category for the AU-only variants.
        analog = re.sub(r'(mono|stereo)$', '', key)
        metadata[f'airwindows.{key}'] = {
            'name': name, 'category': categories.get(key, categories.get(analog, 'Other')),
            'summary': summaries.get(key, ''), 'source': host,
        }

    units_dir = VENDOR / 'airwindows'
    for bucket in range(32):
        write(units_dir / f'bank_{bucket:02d}.cpp',
              '// Generated by tools/import_effects.py. See the Airwindows MIT notice.\n'
              '#include "host.hpp"\n\n' + '\n'.join(units[bucket::32]))
    write(VENDOR / 'airwindows_decls.inc', '\n'.join(
        f'Effect* {factory}(float);' for _, factory in entries) + '\n')
    write(VENDOR / 'airwindows_entries.inc', '\n'.join(
        f'{{"{effect}", {factory}}},' for effect, factory in sorted(entries)) + '\n')
    write(VENDOR / 'airwindows_info.json', json.dumps(metadata, ensure_ascii=True, indent=2) + '\n')
    shutil.copyfile(path / 'LICENSE', VENDOR / 'AIRWINDOWS-LICENSE.txt')


def daisysp(path):
    shutil.copytree(path / 'Source', VENDOR / 'daisysp', dirs_exist_ok=True)
    pitch = VENDOR / 'daisysp' / 'Effects' / 'pitchshifter.h'
    # Independent playback decks can run on different threads.
    write(pitch, source(pitch).replace('static uint32_t seed = 1;',
                                     'static thread_local uint32_t seed = 1;')
          .replace('sr_           = sr;', '''sr_           = sr;
        transpose_ = prev_phs_a_ = prev_phs_b_ = mod_a_amt_ = mod_b_amt_ = 0.0f;
        slewed_mod_[0] = slewed_mod_[1] = mod_coeff_[0] = mod_coeff_[1] = 0.0f;''', 1))
    ladder = VENDOR / 'daisysp' / 'Filters' / 'ladder.cpp'
    write(ladder, source(ladder).replace('__attribute__((optimize("unroll-loops"))) void', 'void'))
    shutil.copyfile(path / 'LICENSE', VENDOR / 'DAISYSP-LICENSE.txt')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('airwindows', type=Path)
    parser.add_argument('daisysp', type=Path)
    args = parser.parse_args()
    check_revision(args.airwindows, AIRWINDOWS)
    check_revision(args.daisysp, DAISYSP)
    airwindows(args.airwindows)
    daisysp(args.daisysp)
