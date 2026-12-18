"""Generate Flutter's registry from the compiled catalog example's metadata."""

import argparse
import json
import math
import subprocess
from pathlib import Path

PACKAGE = Path(__file__).resolve().parents[1]
ASSET = PACKAGE.parents[1] / 'assets' / 'audio' / 'effect_catalog.json'
DAISY = {
    'autowah': ('Auto Wah', '自动哇音', 'Modulation'),
    'chorus': ('Chorus', '合唱', 'Modulation'),
    'crossfade': ('CrossFade', '交叉混合', 'Stereo'),
    'dcblock': ('DC Block', '直流滤除', 'Utility'),
    'decimator': ('Decimator', '位深与采样率削减', 'Lo-Fi'),
    'delayline': ('Delay Line', '延迟回声', 'Ambience'),
    'fir': ('FIR Filter', 'FIR 滤波', 'Filter'),
    'flanger': ('Flanger', '镶边', 'Modulation'),
    'granularplayer': ('Granular Player', '颗粒采样', 'Sampling'),
    'ladder': ('Ladder Filter', '阶梯滤波', 'Filter'),
    'limiter': ('Limiter', '峰值限幅', 'Dynamics'),
    'looper': ('Looper', '片段循环', 'Sampling'),
    'onepole': ('One Pole', '一阶滤波', 'Filter'),
    'overdrive': ('Overdrive', '过载', 'Distortion'),
    'phaser': ('Phaser', '移相', 'Modulation'),
    'pitchshifter': ('Pitch Shifter', '变调', 'Modulation'),
    'resonator': ('Resonator', '模态共振', 'Filter'),
    'samplehold': ('Sample & Hold', '采样保持', 'Lo-Fi'),
    'sampleratereducer': ('Sample Rate Reducer', '采样率削减', 'Lo-Fi'),
    'soap': ('Second Order All Pass', '二阶全通', 'Filter'),
    'string': ('Karplus String', '弦振共鸣', 'Filter'),
    'svf': ('State Variable Filter', '状态变量滤波', 'Filter'),
    'tremolo': ('Tremolo', '颤音', 'Modulation'),
    'wavefolder': ('Wavefolder', '波形折叠', 'Distortion'),
}


def export(executable):
    info = PACKAGE / 'native' / 'catalog' / 'vendor' / 'airwindows_info.json'
    metadata = json.loads(info.read_text(encoding='utf-8'))
    metadata.update({f'daisysp.{key}': {'name': name, 'nameZh': chinese,
                                      'category': category, 'summary': '', 'source': 'daisy'}
                     for key, (name, chinese, category) in DAISY.items()})
    rows = {}
    active = None
    for line in subprocess.check_output([str(executable)], encoding='utf-8').splitlines():
        if line.startswith('\t'):
            _, value, label = line.split('\t', 2)
            default = float(value)
            if not math.isfinite(default):
                raise ValueError(f'{active["id"]} {label}: invalid default {value}')
            active['parameters'].append({'label': label, 'default': min(1, max(0, default))})
        else:
            if line in rows:
                raise ValueError(f'Duplicate native effect: {line}')
            active = rows[line] = {'id': line, **metadata[line], 'parameters': []}
    if rows.keys() != metadata.keys():
        raise ValueError('The compiled registry and effect metadata disagree')
    catalog = sorted(rows.values(), key=lambda item: (item['name'].casefold(), item['id']))
    ASSET.parent.mkdir(parents=True, exist_ok=True)
    ASSET.write_text(json.dumps(catalog, ensure_ascii=True, indent=2) + '\n', encoding='utf-8')
    print(f'Exported {len(catalog)} effects, {sum(len(p["parameters"]) for p in catalog)} controls')


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('executable', type=Path, help='Path to the compiled catalog example')
    export(cli.parse_args().executable.resolve(strict=True))
