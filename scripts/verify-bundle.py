#!/usr/bin/env python3
"""Verify the packaged application's actual binaries and dependency paths."""
import json
import pathlib
import subprocess
import sys
bundle = pathlib.Path(sys.argv[1]).resolve()
frameworks = bundle / 'Contents/Frameworks'
executable_dir = bundle / 'Contents/MacOS'
records = []
errors = []
no_qt = '--no-qt' in sys.argv[2:]
for path in bundle.rglob('*'):
    if no_qt and (path.name.startswith('Qt') or path.suffix == '.dylib' and path.name.startswith('libq')):
        errors.append(f'原生包包含 Qt 组件: {path.relative_to(bundle)}')
    if not path.is_file() or path.is_symlink():
        continue
    kind = subprocess.check_output(['file', '-b', str(path)], text=True)
    if 'Mach-O' not in kind:
        continue
    arch = subprocess.check_output(['lipo', '-archs', str(path)], text=True).strip()
    if arch != 'arm64':
        errors.append(f'非 arm64 组件: {path}: {arch}')
    commands = subprocess.check_output(['otool', '-l', str(path)], text=True)
    minimum = ''
    for line in commands.splitlines():
        if line.strip().startswith('minos '):
            minimum = line.split()[1]
    deps = subprocess.check_output(['otool', '-L', str(path)], text=True).splitlines()[1:]
    for line in deps:
        dep = line.strip().split(' (')[0]
        if no_qt and '/Qt' in dep:
            errors.append(f'原生包链接了 Qt: {path.relative_to(bundle)} → {dep}')
        if dep.startswith(('/System/Library/', '/usr/lib/')):
            continue
        target = dep.replace('@executable_path', str(executable_dir)).replace('@loader_path', str(path.parent)).replace('@rpath', str(frameworks))
        if target.startswith('/opt/') or not pathlib.Path(target).exists():
            errors.append(f'依赖未包含: {path.relative_to(bundle)} → {dep}')
    records.append({'文件': str(path.relative_to(bundle)), '架构': arch, '构建最低系统': minimum})
print(json.dumps({'应用': bundle.name, '二进制数量': len(records), '组件': records, '错误': errors}, ensure_ascii=False, indent=2))
sys.exit(bool(errors) or not records)
