"""Exercise the security boundary on reviewed startup overrides without root."""
import copy
import importlib.util
from pathlib import Path
import sys
import types
import unittest
from unittest.mock import patch
import yaml

ROOT = Path(__file__).resolve().parents[2]
SCRIPTS = ROOT / 'files/podman2'
sys.path.insert(0, str(SCRIPTS))
spec = importlib.util.spec_from_file_location('profile_converge', SCRIPTS / 'converge.py')
converge = importlib.util.module_from_spec(spec)
with patch('pwd.getpwnam', return_value=types.SimpleNamespace(pw_uid=1001)):
    spec.loader.exec_module(converge)


class Contracts(unittest.TestCase):
    def record(self, name):
        profile = yaml.safe_load((SCRIPTS / 'images' / name / '1/profile.yaml').read_text())
        return {'name': name, 'profile': profile, 'level': 's0:c850,c851',
                'bindings': {key: {'path': f'/var/lib/sunet-podman2/data/{name}/{key}',
                                   'level': 's0:c850,c851'} for key in profile['datasets']},
                'quadlet': '[Container]\n' + '\n'.join(
                    f'{k}={v}' for k, v in profile['unit_contract'].items())}

    def test_all_four_reviewed_contracts_validate(self):
        for name in ('nextcloud', 'haproxy', 'proxysql', 'mariadb'):
            with self.subTest(name=name):
                converge.validate(self.record(name))

    def test_nextcloud_override_is_mandatory_and_exact(self):
        original = self.record('nextcloud')
        for replacement in ('', 'Entrypoint=["/bin/sh"]',
                            'Entrypoint=["/usr/bin/supervisord"]\nEntrypoint=["/bin/sh"]'):
            record = copy.deepcopy(original)
            record['quadlet'] = record['quadlet'].replace(
                'Entrypoint=["/usr/bin/supervisord"]', replacement)
            with self.subTest(replacement=replacement), self.assertRaises(ValueError):
                converge.validate(record)

    def test_unreviewed_overrides_fail_for_other_images(self):
        for name in ('haproxy', 'proxysql', 'mariadb'):
            record = self.record(name)
            record['quadlet'] += '\nEntrypoint=["/bin/sh"]'
            with self.subTest(name=name), self.assertRaises(ValueError):
                converge.validate(record)

    def test_no_shell_or_generic_loader_in_nextcloud_and_haproxy(self):
        for name in ('nextcloud', 'haproxy'):
            paths = {e['target'] for e in self.record(name)['profile']['executables']}
            self.assertFalse(paths & {'/usr/bin/bash', '/usr/bin/dash', '/bin/busybox',
                                     '/usr/bin/su', '/usr/bin/env'})

    def test_image_volumes_cannot_shadow_reviewed_bindings(self):
        record = self.record('haproxy')
        release = {'tag': record['profile']['tag'], 'domain': record['profile']['domain'],
                   'level': record['level'], 'mounts': []}
        self.assertIn('\nImageVolume=ignore\n', converge.unit(record, release))
        record['quadlet'] += '\nImageVolume=anonymous'
        with self.assertRaises(ValueError):
            converge.validate(record)


if __name__ == '__main__':
    unittest.main()
