#!/usr/bin/env python3
"""Read the official SDK/runtime contract used by Varnish package builds."""
from __future__ import annotations

import argparse
import json
from pathlib import Path, PurePosixPath
import re
import shlex

import package_contract as native


def load(path: Path, engine: str, target: str) -> dict:
    data = json.loads(path.read_text())
    if not isinstance(data, dict):
        raise ValueError('official SDK metadata must be an object')
    if data.get('engine') != engine or data.get('target') != target:
        raise ValueError('official SDK metadata belongs to another engine or target')
    version = engine.removeprefix('varnish-')
    if not isinstance(data.get('runtime_version'), str) or not re.fullmatch(re.escape(version) + r'-[A-Za-z0-9+.:~_-]+', data['runtime_version']):
        raise ValueError('official runtime version disagrees with the catalog engine')
    abi = data.get('strict_abi', '')
    deb = re.fullmatch(r'varnishd-abi-[0-9a-f]{40}', abi)
    isa = native.RPM_ISA_BY_ARCH.get(target.rsplit('-', 1)[-1], '')
    rpm = re.fullmatch(r'varnishd\(abi\)' + re.escape(isa) + r' = [0-9a-f]{40}', abi) if isa else None
    if not (deb if target.startswith(('debian-', 'ubuntu-')) else rpm):
        raise ValueError('official runtime exposes no valid strict ABI capability')
    directory = data.get('vmod_dir', '')
    if not directory.startswith('/usr/') or '..' in PurePosixPath(directory).parts or str(PurePosixPath(directory)) != directory:
        raise ValueError('invalid official SDK VMOD directory')
    return data


def capture(fmt: str, engine: str, target: str, path: Path) -> dict:
    version, _ = native.installed_engine_requirement(fmt, 'varnish')
    if fmt == 'deb':
        provides = native.run(['dpkg-query', '-W', '-f=${Provides}', 'varnish']).split(',')
        abis = [p.strip() for p in provides if re.fullmatch(r'\s*varnishd-abi-[0-9a-f]{40}\s*', p)]
        sdk = native.run(['dpkg-query', '-W', '-f=${Version}', 'varnish-dev']).strip()
    else:
        provides = native.run(['rpm', '-q', '--provides', 'varnish']).splitlines()
        isa = native.run(['rpm', '--eval', '%{?_isa}']).strip()
        abis = [p for p in provides if p.startswith(f'varnishd(abi){isa} = ')]
        sdk = native.run(['rpm', '-q', '--qf', '%{VERSION}-%{RELEASE}', 'varnish-devel']).strip()
    if len(abis) != 1 or sdk != version:
        raise ValueError('official SDK and runtime do not form one strict ABI cohort')
    data = dict(engine=engine, target=target, runtime_version=version, strict_abi=abis[0],
                vmod_dir=native.run(['pkg-config', '--variable=vmoddir', 'varnishapi']).strip())
    path.write_text(json.dumps(data, indent=2, sort_keys=True) + '\n')
    return load(path, engine, target)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=['capture', 'env'])
    parser.add_argument('--engine', required=True)
    parser.add_argument('--target', required=True)
    parser.add_argument('--metadata', required=True, type=Path)
    parser.add_argument('--format', choices=['deb', 'rpm'])
    args = parser.parse_args()
    data = capture(args.format, args.engine, args.target, args.metadata) if args.command == 'capture' else load(args.metadata, args.engine, args.target)
    for key, name in [('runtime_version', 'UPSTREAM_VERSION'), ('strict_abi', 'STRICT_ABI'), ('vmod_dir', 'VMOD_DIR')]:
        print(f'{name}={shlex.quote(data[key])}')


if __name__ == '__main__':
    main()
