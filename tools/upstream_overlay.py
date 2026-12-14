#!/usr/bin/env python3
"""Isolated experimental package recipes and native solver fixtures; never used by release tooling."""
import itertools
from pathlib import Path
import shutil
import subprocess
import sys

NAME = 'varnish-overlay-vmod-cachetag'


def run(args, **kwargs):
    return subprocess.run([str(a) for a in args], check=True, text=True, **kwargs)


def output(args):
    return subprocess.check_output([str(a) for a in args], text=True).strip()


def dependencies(fmt, strategy, version, abi):
    source = version.split('-')[0]
    major, minor, patch = map(int, source.split('.'))
    ceiling = f'{major}.{minor}.{patch + 1}'
    if fmt == 'deb':
        runtime = {'exact': f'varnish (= {version})',
                   'source': f'varnish (>= {source}-0), varnish (<< {ceiling}~)',
                   'abi': 'varnish'}[strategy]
        return f'{runtime}, {abi}'
    isa = output(['rpm', '--eval', '%{?_isa}'])
    runtime = {'exact': [f'varnish{isa} = {version}'],
               'source': [f'varnish{isa} >= {source}', f'varnish{isa} < {ceiling}'],
               'abi': [f'varnish{isa}']}[strategy]
    return '\n'.join(f'Requires: {item}' for item in runtime + [abi])


def deb(root, name, version, arch, depends='', provides='', payload=None):
    stage = root / (name + '-stage')
    shutil.rmtree(stage, ignore_errors=True)
    if payload:
        shutil.copytree(payload, stage)
    (stage / 'DEBIAN').mkdir(parents=True)
    control = f'Package: {name}\nVersion: {version}\nArchitecture: {arch}\nMaintainer: Experiment <experiment@invalid>\nDescription: Disposable upstream overlay experiment\n'
    if depends:
        control += f'Depends: {depends}\n'
    if provides:
        control += f'Provides: {provides}\n'
    (stage / 'DEBIAN/control').write_text(control)
    package = root / f'{name}_{version}_{arch}.deb'
    run(['dpkg-deb', '--build', '--root-owner-group', stage, package])
    shutil.rmtree(stage)
    return package


def rpm(root, name, version, arch, requires='', provides='', payload=None):
    top = root / (name + '-rpmbuild')
    top.mkdir(parents=True, exist_ok=True)
    ver, rel = version.split('-', 1)
    files = ''
    install = ''
    if payload:
        files = output(['find', payload, '-type', 'f']).replace(str(payload), '')
        install = f'mkdir -p %{{buildroot}}\ncp -a {payload}/. %{{buildroot}}/'
    spec = top / 'test.spec'
    spec.write_text(f'''Name: {name}
Version: {ver}
Release: {rel}
Summary: Disposable overlay experiment
License: MPL-2.0
{requires}
{('Provides: ' + provides) if provides else ''}
%description
Experimental package, not for publication.
%install
{install}
%files
{files}
''')
    run(['rpmbuild', '-bb', '--define', f'_topdir {top}', '--define', '_build_id_links none',
         '--define', 'debug_package %{nil}', spec])
    package = next((top / 'RPMS').glob(f'{arch}/{name}-*.rpm'))
    dest = root / package.name
    shutil.copy2(package, dest)
    shutil.rmtree(top)
    return dest


def package(fmt, out, source, version, abi, directory, arch):
    out = Path(out)
    engine = version.split('-')[0]
    for strategy in ('exact', 'source', 'abi'):
        root = out / strategy
        root.mkdir(parents=True, exist_ok=True)
        deps = dependencies(fmt, strategy, version, abi)
        if fmt == 'deb':
            # Retain native shared-library analysis even though varnish resolves VMOD symbols.
            shlibs = output(['dpkg-shlibdeps', '-O', '-e/tmp/overlay-payload' + directory + '/libvmod_cachetag.so']).split('=', 1)[1]
            artifact = deb(root, NAME, f'{engine}+cachetag{source}-1', arch,
                           deps + ', ' + shlibs, payload=Path('/tmp/overlay-payload'))
            assert abi in output(['dpkg-deb', '-f', artifact, 'Depends']).split(', ')
        else:
            artifact = rpm(root, NAME, f'{engine}-1.cachetag{source}.1', arch,
                           requires=deps, payload=Path('/tmp/overlay-payload'))
            assert abi in output(['rpm', '-qp', '--requires', artifact]).splitlines()


def solver(fmt, evidence, upstream, abi, arch):
    evidence = Path(evidence)
    scratch = Path('/tmp/overlay-solver')
    scratch.mkdir()
    results = []
    # Empty packages isolate dependency decisions from binary compatibility.
    base = '41.2.3-1'
    newer = '41.2.4-1'
    revision = '41.2.3-2'
    fakeabi = 'varnishd-abi-experiment' if fmt == 'deb' else f'varnishd(abi){output(["rpm", "--eval", "%{?_isa}"])} = experiment'
    otherabi = fakeabi.replace('experiment', 'different')
    for strategy, scenario in itertools.product(('exact', 'source', 'abi'),
            ('matching', 'engine-only', 'both', 'incompatible-installed', 'full', 'revision', 'missing-abi', 'same-abi-patch')):
        root = scratch / f'{strategy}-{scenario}'
        repo = root / 'repo'
        repo.mkdir(parents=True)
        maker = deb if fmt == 'deb' else rpm

        def engine(version, capability):
            if fmt == 'deb':
                return maker(repo, 'varnish', version, arch, provides=capability)
            isa = output(['rpm', '--eval', '%{?_isa}'])
            return maker(repo, 'varnish', version, arch, provides=capability + f'\nProvides: varnish{isa} = {version}')

        def vmod(version, target, capability):
            deps = dependencies(fmt, strategy, target, capability)
            kw = {'depends' if fmt == 'deb' else 'requires': deps}
            return maker(repo, NAME, version, arch, **kw)

        old = engine(base, fakeabi)
        initial = vmod('1-1', base, fakeabi)
        installed = root / 'installed'
        installed.mkdir()
        if fmt == 'deb':
            state = installed / 'status'
            def status(path):
                return output(['dpkg-deb', '-f', path]) + '\nStatus: install ok installed\n\n'
            state.write_text(status(old) + ('' if scenario in ('matching', 'incompatible-installed', 'missing-abi') else status(initial)))
        else:
            run(['rpm', '--root', installed, '--initdb'])
            run(['rpm', '--root', installed, '-i', old] + ([] if scenario in ('matching', 'incompatible-installed', 'missing-abi') else [initial]))
        old.unlink()
        if scenario not in ('matching', 'incompatible-installed', 'missing-abi'):
            initial.unlink()
        candidate_version = revision if scenario == 'revision' else base if scenario in ('matching', 'missing-abi') else newer
        capability = fakeabi if scenario in ('matching', 'revision', 'same-abi-patch') else otherabi
        candidate = engine(candidate_version, capability)
        if scenario == 'both':
            vmod('2-1', newer, otherabi)
        if scenario in ('incompatible-installed', 'missing-abi'):
            if fmt == 'deb':
                state.write_text(status(candidate))
            else:
                run(['rpm', '--root', installed, '-U', '--replacepkgs', candidate])
        log = evidence / f'solver-{strategy}-{scenario}.txt'
        if fmt == 'deb':
            indexes = output(['dpkg-scanpackages', '--multiversion', repo, '/dev/null'])
            (repo / 'Packages').write_text(indexes + '\n')
            lists = root / 'lists'
            (lists / 'partial').mkdir(parents=True)
            sources = root / 'sources.list'
            sources.write_text(f'deb [trusted=yes] file:{repo} ./\n')
            cmd = ['apt-get', '-o', f'Dir::State::status={state}', '-o', f'Dir::State::lists={lists}',
                   '-o', f'Dir::Etc::sourcelist={sources}', '-o', 'Dir::Etc::sourceparts=-',
                   '-o', 'APT::Get::List-Cleanup=0', '-o', 'APT::Sandbox::User=root']
            run(cmd + ['update'], stdout=subprocess.DEVNULL)
            action = ['install', NAME] if scenario in ('matching', 'incompatible-installed', 'missing-abi') else ['dist-upgrade' if scenario == 'full' else 'upgrade']
            proc = subprocess.run(cmd + ['-s'] + action, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        else:
            run(['createrepo_c', repo], stdout=subprocess.DEVNULL)
            cmd = ['dnf', '-y', '--installroot', str(installed), '--releasever=10', '--disablerepo=*',
                   '--repofrompath', f'fixture,file://{repo}', '--setopt=fixture.gpgcheck=0']
            action = ['install', NAME] if scenario in ('matching', 'incompatible-installed', 'missing-abi') else ['upgrade']
            if scenario == 'full':
                action += ['--allowerasing', '--best']
            before_version = output(['rpm', '--root', installed, '-q', '--qf', '%{VERSION}-%{RELEASE}', 'varnish'])
            had_module = subprocess.run(['rpm', '--root', installed, '-q', NAME], stdout=subprocess.DEVNULL).returncode == 0
            proc = subprocess.run(cmd + action, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        log.write_text('SYNTHETIC metadata; ' + ('APT simulation' if fmt == 'deb' else 'DNF installroot transaction') + '\n' + proc.stdout)
        if fmt == 'deb':
            changed = 'Inst varnish ' in proc.stdout
            removed = f'Remv {NAME} ' in proc.stdout
        else:
            changed = output(['rpm', '--root', installed, '-q', '--qf', '%{VERSION}-%{RELEASE}', 'varnish']) != before_version
            removed = had_module and subprocess.run(['rpm', '--root', installed, '-q', NAME], stdout=subprocess.DEVNULL).returncode != 0
        if scenario == 'matching':
            assert proc.returncode == 0, log
        elif scenario in ('incompatible-installed', 'missing-abi'):
            assert proc.returncode != 0, log
        elif scenario in ('engine-only', 'full'):
            assert proc.returncode != 0 or not changed or removed, log
        elif scenario == 'both':
            assert proc.returncode == 0 and changed, log
        elif scenario == 'revision':
            assert (proc.returncode == 0 and changed) if strategy != 'exact' else not changed, log
        elif scenario == 'same-abi-patch':
            assert (proc.returncode == 0 and changed) if strategy == 'abi' else not changed, log
        results.append(f'{strategy}\t{scenario}\texit={proc.returncode} engine_changed={changed} vmod_removed={removed}\t{log.name}')
    # Engine source version sorts first so a patch upgrade works even with unchanged VMOD source.
    versions = ['41.2.3+cachetag1.0.4-1', '41.2.3+cachetag1.0.4-2', '41.2.3+cachetag1.0.5-1', '41.2.4+cachetag1.0.4-1']
    if fmt == 'rpm':
        versions = ['41.2.3-1.cachetag1.0.4.1', '41.2.3-1.cachetag1.0.4.2', '41.2.3-1.cachetag1.0.5.1', '41.2.4-1.cachetag1.0.4.1']
    for left, right in zip(versions, versions[1:]):
        if fmt == 'deb':
            run(['dpkg', '--compare-versions', left, 'lt', right])
        else:
            assert output(['rpm', '--eval', f'%[v"{left}" < v"{right}" ? 1 : 0]']) == '1'
    (evidence / 'solver-summary.txt').write_text('\n'.join(results) + '\nVersion ordering: PASS\n')


if __name__ == '__main__':
    {'package': package, 'solver': solver}[sys.argv[1]](*sys.argv[2:])
