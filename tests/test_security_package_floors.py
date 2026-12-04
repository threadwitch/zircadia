"""Offline shell fixtures. A build must still run the actual DNF/RPM transaction."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SOURCE = (Path(__file__).resolve().parents[1] / 'build_files/05-util-install.sh').read_text()
FLATPAK = SOURCE[SOURCE.index('rpm_evr()'):SOURCE.index('dnf -y --enablerepo=terra install')]
HELIUM = SOURCE[SOURCE.index('dnf -y --enablerepo=terra install --from-repo=terra'):SOURCE.index('# Apparently this should help')]
TAILSCALE = SOURCE[SOURCE.index('# Keep the inherited Tailscale package;'):]
HELPERS = FLATPAK[:FLATPAK.index('# Temporary, Fedora')]
MOCK = r'''#!/usr/bin/env python3
import json, os, pathlib, sys
mode = pathlib.Path(sys.argv[0]).name
args = sys.argv[1:]
p = pathlib.Path(os.environ['STATE'])
s = json.loads(p.read_text())
with open(os.environ['LOG'], 'a') as f:
    print(json.dumps([mode, *args]), file=f)
if mode == 'rpm':
    if args == ['--eval', '%{fedora}']:
        print(s['fedora'])
    elif args[0] == '--eval':
        a, b = map(os.environ.__getitem__, ['INSTALLED_EVR', 'MINIMUM_EVR'])
        assert 'rpm.ver(' in args[1]
        # Only compares the explicitly listed ordinary test fixture EVRs.
        import re
        def k(e): return tuple(map(int, re.findall(r'\d+', e)))
        print(str(k(a) >= k(b)).lower())
    elif args[-1] not in s['packages']:
        sys.exit(1)
    elif args[-2] == '%{VENDOR}':
        print(s.get('vendor', 'Fedora Project'))
    else:
        print(s['packages'][args[-1]])
elif mode == 'curl':
    pathlib.Path(args[-1]).write_bytes(b'test fixture, not a real RPM')
elif mode == 'sha256sum':
    print(sys.stdin.read(), end='')
    sys.exit(s.get('checksum_exit', 0))
elif mode == 'rpmkeys':
    sys.exit(s.get('signature_exit', 0))
elif mode == 'dnf':
    if '--enablerepo=updates' in args:
        packages = s.get('stable', {})
    elif '--setopt=localpkg_gpgcheck=1' in args:
        packages = s.get('local', {})
    else:
        packages = {}
    s['packages'].update(packages)
    p.write_text(json.dumps(s))
'''


class SecurityPackageFloorsTests(unittest.TestCase):
    names = ['flatpak.x86_64', 'flatpak-selinux.noarch', 'flatpak-session-helper.x86_64']
    old = '0:1.19.0^really1.18.4-1.fc45'
    fixed = '0:1.19.0^really1.18.6-1.fc45'

    def run_script(self, block=FLATPAK, **overrides):
        with tempfile.TemporaryDirectory() as temp:
            t = Path(temp)
            mock = t / 'mock'
            mock.write_text(MOCK)
            mock.chmod(0o755)
            for command in ['rpm', 'dnf', 'curl', 'sha256sum', 'rpmkeys']:
                (t / command).symlink_to(mock)
            packages = {**dict.fromkeys(self.names, self.old), **overrides.pop('package_overrides', {})}
            state = {**dict(fedora=45, packages=packages), **overrides}
            (t / 'state.json').write_text(json.dumps(state))
            env = dict(os.environ, PATH=f'{t}:{os.environ["PATH"]}', STATE=str(t / 'state.json'), LOG=str(t / 'calls'))
            result = subprocess.run(['bash', '-euo', 'pipefail', '-c', block], env=env, capture_output=True, text=True)
            calls = [json.loads(line) for line in (t / 'calls').read_text().splitlines()]
            return result, calls

    def test_stable_fix_uses_no_override(self):
        result, calls = self.run_script(stable=dict.fromkeys(self.names, self.fixed))
        self.assertEqual(result.returncode, 0, result.stderr)
        install, = [c for c in calls if c[0] == 'dnf']
        self.assertIn('--disablerepo=*', install)
        self.assertIn('--enablerepo=updates', install)
        self.assertEqual(install[-3:], self.names)
        self.assertFalse(any(c[0] in ('curl', 'rpmkeys') for c in calls))

    def test_testing_override_is_exact_signed_and_repo_free(self):
        result, calls = self.run_script(local=dict.fromkeys(self.names, self.fixed))
        self.assertEqual(result.returncode, 0, result.stderr)
        downloads = [c for c in calls if c[0] == 'curl']
        checksigs = [c for c in calls if c[0] == 'rpmkeys']
        checksums = [c for c in calls if c[0] == 'sha256sum']
        fallback, = [c for c in calls if c[0] == 'dnf' and '--enablerepo=updates' not in c]
        self.assertEqual(len(downloads), 3)
        self.assertEqual(len(checksigs), 3)
        self.assertEqual(len(checksums), 3)
        self.assertIn('--disablerepo=*', fallback)
        self.assertIn('--setopt=localpkg_gpgcheck=1', fallback)
        self.assertFalse(any('enablerepo' in arg for arg in fallback))
        self.assertEqual([c[-1] for c in downloads], fallback[-3:])
        for download, checksig, name_arch in zip(downloads, checksigs, self.names):
            name, arch = name_arch.rsplit('.', 1)
            self.assertIn(f'/data/signed/f577861e/{arch}/{name}-{self.fixed[2:]}.{arch}.rpm', download[-3])
            self.assertIn('_pkgverify_level all', checksig)
            self.assertIn('--proto-redir', download)
            self.assertEqual(download[download.index('--proto-redir') + 1], '=https')
            self.assertLess(calls.index(checksig), calls.index(fallback))

    def test_bad_signature_and_checksum_abort_before_local_upgrade(self):
        for f in ('checksum_exit', 'signature_exit'):
            with self.subTest(failure=f):
                result, calls = self.run_script(**{f: 1})
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(any('--setopt=localpkg_gpgcheck=1' in c for c in calls))

    def test_fallback_partial_upgrade_is_rejected(self):
        result, _ = self.run_script(local={self.names[0]: self.fixed})
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Expected aligned Fedora Flatpak packages', result.stderr)

    def test_newer_aligned_fedora_family_is_kept_without_download(self):
        result, calls = self.run_script(package_overrides=dict.fromkeys(
            self.names, '1:1.18.8-2.fc45'))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(any(c[0] in ('dnf', 'curl') for c in calls))

    def test_helium_uses_terra_and_rejects_old_version(self):
        for version, success in [
            ('0:0.22.6.1-1.fc45', True),
            ('0:0.22.7.1-1.fc45', True),
            ('0:0.22.5.1-1.fc45', False),
            ('0:0.22.1.1-1.fc45', False),
        ]:
            with self.subTest(version=version):
                result, calls = self.run_script(HELPERS + HELIUM, package_overrides={'helium-browser-bin.x86_64': version})
                self.assertEqual(result.returncode == 0, success, result.stderr)
                install, = [c for c in calls if c[0] == 'dnf']
                self.assertIn('--from-repo=terra', install)

    def test_inherited_tailscale_is_checked_but_not_reinstalled(self):
        for version, success in [('0:1.104.7-1', True), ('0:1.102.5-1.fc45', False)]:
            with self.subTest(version=version):
                result, calls = self.run_script(FLATPAK + TAILSCALE,
                    package_overrides={**dict.fromkeys(self.names, self.fixed), 'tailscale.x86_64': version})
                self.assertEqual(result.returncode == 0, success, result.stderr)
                self.assertFalse(any(c[0] == 'dnf' for c in calls))
