"""Monitoring must see expected-but-missing, held and unhealthy workloads."""
import copy
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

source = Path(__file__).resolve().parents[2] / 'files/podman2/check-containers.py'
spec = importlib.util.spec_from_file_location('monitoring', source)
monitor = importlib.util.module_from_spec(spec)
spec.loader.exec_module(monitor)


class Monitoring(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        root = Path(self.tmp.name)
        for key in ('BASE', 'CATALOG'):
            p = patch.object(monitor, key, root / key)
            p.start()
            self.addCleanup(p.stop)
        monitor.CATALOG.write_text(json.dumps({'name': 'app'}) + '\n')
        (monitor.BASE / 'active').mkdir(parents=True)
        self.receipt = monitor.BASE / 'active/app.json'
        self.receipt.write_text(json.dumps({'image': 'abc', 'domain': 'app_t', 'level': 's0:c800,c801'}))
        self.container = {'Name': 'app', 'Image': 'sha256:abc',
                          'ProcessLabel': 'system_u:system_r:app_t:s0:c800,c801',
                          'State': {'Running': True, 'Health': {'Status': 'healthy'}}}

    def check(self, container=None):
        value = self.container if container is None else container
        with patch.object(monitor, 'output', side_effect=['', 'active', json.dumps([value])]):
            return monitor.check()

    def test_healthy(self):
        self.assertEqual(self.check()[0], 0)

    def test_running_container_with_inactive_unit_is_critical(self):
        with patch.object(monitor, 'output', side_effect=['', 'inactive', json.dumps([self.container])]):
            self.assertEqual(monitor.check()[0], 2)

    def test_stopped_unhealthy_starting_and_wrong_release(self):
        for change, expected in (({'State': {'Running': False}}, 2),
                                 ({'State': {'Running': True, 'Health': {'Status': 'unhealthy'}}}, 2),
                                 ({'State': {'Running': True, 'Health': {'Status': 'starting'}}}, 1),
                                 ({'Image': 'unreviewed'}, 2),
                                 ({'ProcessLabel': 'system_u:system_r:container_t:s0'}, 2)):
            with self.subTest(change=change):
                container = copy.deepcopy(self.container)
                container.update(change)
                self.assertEqual(self.check(container)[0], expected)

    def test_missing_receipt_and_holds_are_critical(self):
        for path in (monitor.BASE / 'holds/app/failed', monitor.BASE / 'operator-holds/app'):
            path.parent.mkdir(parents=True)
            path.touch()
            self.assertEqual(self.check()[0], 2)
            path.unlink()
        self.receipt.unlink()
        self.assertEqual(self.check()[0], 2)

    def test_empty_catalog_is_unknown(self):
        monitor.CATALOG.write_text('\n')
        with patch.object(monitor, 'output', return_value=''):
            self.assertEqual(monitor.check()[0], 3)

    def test_missing_container_and_runtime_errors_are_critical_without_leaking_output(self):
        error = subprocess.CalledProcessError(1, 'inspect', output='private environment data')
        for answers in ([error], ['', error], ['', 'active', error]):
            with patch.object(monitor, 'output', side_effect=answers), \
                    patch.object(monitor.sys, 'argv', ['check']), patch('builtins.print') as printed:
                self.assertEqual(monitor.main(), 2)
                self.assertNotIn('private environment data', str(printed.call_args))


if __name__ == '__main__':
    unittest.main()
