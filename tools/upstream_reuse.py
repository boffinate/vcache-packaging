#!/usr/bin/env python3
"""Reuse immutable VMOD release bytes when the source, version and native ABI still match."""
from __future__ import annotations

import argparse
import base64
import hashlib
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import tempfile
from urllib.parse import quote

import matrix
import package_contract as native
import release_gate
import release_publish
import upstream_varnish
import yaml_subset


def packaging_inputs(vmod):
    package = {key: value for key, value in vmod['package'].items()
               if key not in ('promoted', 'families', 'targets', 'varnish_package')}
    package.setdefault('revision', '1')
    return dict(package=package, upstream=vmod['upstream'], build=vmod.get('build', 'autotools'),
                engine_source=vmod.get('engine_source'), source_api_family=vmod.get('source_api_family'))


def validate(path, target, engine, vmod, upstream):
    fields = native.container_fields(path, target)
    version = matrix.vmod_package_version(matrix.resolve_source(vmod, engine)['version'], engine, vmod)
    expected = version['deb'] if target['format'] == 'deb' else f"{version['rpm_version']}-{version['rpm_release']}"
    actual = fields['Version']
    if actual != expected and not (target['format'] == 'rpm' and actual.startswith(expected + '.')):
        return False
    if fields['Package'] != matrix.engine_vmod_package_name(engine, vmod['id']) or fields['Architecture'] != target['package_arch']:
        raise ValueError('published VMOD identity or architecture disagrees with the catalog')
    if target['format'] == 'deb':
        deps = [item.strip() for item in fields['Depends'].split(',')]
        runtime = 'varnish'
        command = f'dpkg-deb --fsys-tarfile {shlex.quote("/packages/" + path.name)} | tar -tf -'
    else:
        deps = fields['Requires']
        runtime = 'varnish' + native.RPM_ISA_BY_ARCH[target['package_arch']]
        command = f'rpm -qpl {shlex.quote("/packages/" + path.name)}'
    if runtime not in deps or upstream['strict_abi'] not in deps:
        raise ValueError('published VMOD version requires another ABI; bump package.revision')
    payload = native._container_run(path, target, command).splitlines()
    if native.normalized_vmod_payload(payload) != native.expected_vmod_payload(upstream['vmod_dir'], matrix.vmod_modules(vmod)):
        raise ValueError('published VMOD version has another installation layout; bump package.revision')
    return True


def reuse(api, catalog, engine_id, vmod_id, target_id, metadata, out):
    engine = matrix.find_engine(catalog, engine_id)
    vmod = matrix.find_vmod(catalog, vmod_id)
    target = matrix.find_target(catalog, target_id)
    upstream = upstream_varnish.load(metadata, engine_id, target_id)
    name = matrix.engine_vmod_package_name(engine, vmod_id)
    source = matrix.resolve_source(vmod, engine)
    version = matrix.vmod_package_version(source['version'], engine, vmod)
    # Match the same filenames we staged for GitHub. validate() compares the
    # original version inside the package, where a tilde still sorts before a dot.
    if target['format'] == 'deb':
        prefix = f"{name}_{version['deb']}_"
        suffix = f"{target['package_arch']}.deb"
    else:
        prefix = f"{name}-{version['rpm_version']}-{version['rpm_release']}."
        suffix = f"{target['package_arch']}.rpm"
    prefix = release_gate.github_release_asset_name(Path(prefix))
    tag_pattern = re.compile(re.escape(engine_id) + r'-r[1-9][0-9]*-' + re.escape(target_id))
    for release in release_publish._releases(api):
        tag = release.get('tag_name', '')
        if not tag_pattern.fullmatch(tag) or release.get('draft') or release.get('prerelease') or not release.get('immutable'):
            continue
        assets = release_publish._release_assets(release)
        for filename, asset in assets.items():
            if target['format'] == 'deb':
                if filename != prefix + suffix:
                    continue
            elif not (filename.startswith(prefix) and filename.endswith('.' + suffix)):
                continue
            record = api.request('GET', f'repos/{api.repo}/contents/vmods/{vmod_id}.yml?ref={quote(tag, safe="")}')
            previous = yaml_subset.parse(base64.b64decode(record['content']).decode())
            previous_source = matrix.resolve_source(previous, engine)
            if any(previous_source[key] != source[key] for key in ('commit', 'version')) or packaging_inputs(previous) != packaging_inputs(vmod):
                raise ValueError('published VMOD version has different source or packaging; bump package.revision')
            with tempfile.TemporaryDirectory() as directory:
                package = Path(directory) / filename
                result = api._run(['gh', 'api', '-H', 'Accept: application/octet-stream', asset['url']],
                                  output_path=package, stderr=subprocess.PIPE)
                if result.returncode:
                    raise ValueError('cannot download published VMOD asset')
                digest = hashlib.sha256(package.read_bytes()).hexdigest()
                if digest != release_publish._digest(api, asset):
                    raise ValueError('published VMOD asset digest mismatch')
                if not validate(package, target, engine, vmod, upstream):
                    continue
                out.mkdir(parents=True, exist_ok=True)
                shutil.copy2(package, out / filename)
                print(f'reused immutable {tag}/{filename}; release cohort will revalidate the current runtime')
                return True
    return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('engine', 'vmod', 'target', 'metadata', 'out'):
        parser.add_argument('--' + key, required=True)
    args = parser.parse_args()
    repo = os.environ.get('GITHUB_REPOSITORY')
    if not repo:
        return 1
    try:
        hit = reuse(release_publish.GhApi(repo), matrix.load_catalog(matrix.default_root()), args.engine, args.vmod,
                    args.target, Path(args.metadata), Path(args.out))
        return 0 if hit else 1
    except (OSError, ValueError, release_publish.PublishError, native.ContractError) as exc:
        print(f'VMOD reuse failed: {exc}')
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
