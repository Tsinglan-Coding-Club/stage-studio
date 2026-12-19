#!/usr/bin/env python3
"""从应用清单读取发行版本，并生成排练速查页；只使用 Python 标准库。"""
import argparse
from pathlib import Path
import plistlib
import re
import sys

ROOT = Path(__file__).resolve().parent.parent


def read_versions(plist=ROOT / 'Resources/Info.plist'):
    with Path(plist).open('rb') as source:
        info = plistlib.load(source)
    values = []
    for key in ('CFBundleShortVersionString', 'CFBundleVersion'):
        value = info.get(key)
        if not isinstance(value, str) or not re.fullmatch(r'[0-9]+(?:\.[0-9]+)*', value):
            raise ValueError(f'{plist}: 缺少或无效的 {key}')
        values.append(value)
    return tuple(values)


def render_guide():
    version, _ = read_versions()
    return (ROOT / 'Tools/RehearsalGuide.html').read_text(encoding='utf-8').replace('@VERSION@', version)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('field', choices=('version', 'build', 'guide'))
    args = parser.parse_args()
    try:
        version, build = read_versions()
        if args.field == 'guide':
            sys.stdout.write(render_guide())
        else:
            print(version if args.field == 'version' else build)
    except (OSError, ValueError, plistlib.InvalidFileException) as error:
        parser.exit(1, f'{error}\n')
