"""SELinux activation must stop at a reboot boundary and never bypass relabelling."""
import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

source = Path(__file__).resolve().parents[2] / 'files/podman2/debian-host.py'
spec = importlib.util.spec_from_file_location('debian_host', source)
host = importlib.util.module_from_spec(spec)
spec.loader.exec_module(host)


class Activation(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        for name, value in {'CONFIG': 'config', 'RELABEL': 'autorelabel', 'STATE': 'state',
                            'BOOT_ID': 'boot-id', 'CMDLINE': 'cmdline'}.items():
            p = patch.object(host, name, self.root / value)
            p.start()
            self.addCleanup(p.stop)
        host.CONFIG.write_text('SELINUX=permissive\nSELINUXTYPE=default\n')
        host.BOOT_ID.write_text('first-boot\n')
        host.CMDLINE.write_text('root=/dev/vda1 security=selinux')

    def test_first_activation_schedules_one_relabel_and_reboot(self):
        def command(*args):
            if args == ('/usr/sbin/selinux-activate',):
                host.RELABEL.touch()
            return 'Disabled'
        with patch.object(host, 'run', side_effect=command) as run, \
                patch.object(Path, 'is_file', return_value=True), \
                patch.object(host, 'request_reboot') as reboot:
            host.apply()
            self.assertTrue(host.pending())
            self.assertEqual(host.setting('SELINUX'), 'permissive')
            self.assertEqual([c.args for c in run.call_args_list].count(('/usr/sbin/selinux-activate',)), 1)
            reboot.assert_called_once()
            # A second apply before reboot must not reschedule filesystem labelling.
            host.apply()
            self.assertEqual([c.args for c in run.call_args_list].count(('/usr/sbin/selinux-activate',)), 1)
            self.assertNotIn(('/usr/sbin/setenforce', '1'), [c.args for c in run.call_args_list])

    def test_failed_activation_reboot_is_not_an_endless_relabel_loop(self):
        host.write(host.STATE / 'activation-boot-id', 'older-boot\n')
        with patch.object(host, 'run', return_value='Disabled') as run, \
                patch.object(Path, 'is_file', return_value=True):
            with self.assertRaisesRegex(ValueError, 'still disabled after'):
                host.apply()
            self.assertNotIn(('/usr/sbin/selinux-activate',), [c.args for c in run.call_args_list])

    def test_not_ready_before_activation(self):
        with patch.object(host, 'run', return_value='Disabled'):
            self.assertFalse(host.ready())

    def test_pending_boot_is_not_workload_ready(self):
        host.RELABEL.touch()
        host.write(host.STATE / 'activation-boot-id', host.BOOT_ID.read_text())
        with patch.object(host, 'run') as run:
            self.assertTrue(host.pending())
            self.assertFalse(host.ready())
            run.assert_not_called()
        host.BOOT_ID.write_text('second-boot\n')
        self.assertFalse(host.pending())

    def test_no_enforcement_while_relabel_pending(self):
        host.RELABEL.touch()
        with patch.object(host, 'run', return_value='Permissive') as run:
            with self.assertRaisesRegex(ValueError, 'relabelling is pending'):
                host.apply()
            self.assertNotIn(('/usr/sbin/setenforce', '1'), [c.args for c in run.call_args_list])

    def test_enable_after_relabel_and_label_checks(self):
        answers = {
            ('/usr/sbin/getenforce',): 'Permissive',
            ('/usr/bin/sestatus',): 'Loaded policy name: default',
            ('/usr/bin/systemctl', 'is-active', 'auditd'): 'active',
        }
        def command(*args):
            if args == ('/usr/sbin/setenforce', '1'):
                answers[('/usr/sbin/getenforce',)] = 'Enforcing'
            return answers.get(args, '')
        with patch.object(host, 'run', side_effect=command) as run:
            host.apply()
            self.assertTrue(host.ready())
            calls = [c.args for c in run.call_args_list]
            self.assertLess(next(i for i, c in enumerate(calls) if c[0].endswith('matchpathcon')),
                            calls.index(('/usr/sbin/setenforce', '1')))
            self.assertNotIn(('/usr/sbin/selinux-activate',), calls)
        self.assertEqual(host.setting('SELINUX'), 'enforcing')

    def test_different_policy_is_not_overwritten(self):
        host.CONFIG.write_text('SELINUX=permissive\nSELINUXTYPE=mls\n')
        with self.assertRaisesRegex(ValueError, 'default policy'):
            host.apply()
        self.assertIn('SELINUXTYPE=mls', host.CONFIG.read_text())

    def test_conflicting_kernel_options_fail(self):
        for text in ('selinux=0', 'enforcing=0', 'lsm=landlock,apparmor'):
            with self.subTest(text=text):
                host.CMDLINE.write_text(text)
                with patch.object(host, 'run') as run:
                    with self.assertRaises(ValueError):
                        host.apply()
                    run.assert_not_called()

    def test_enforcing_alone_is_not_readiness(self):
        host.CONFIG.write_text('SELINUX=enforcing\nSELINUXTYPE=default\n')
        with patch.object(host, 'run', side_effect=['Enforcing', 'Loaded policy name: mls']):
            self.assertFalse(host.ready())


if __name__ == '__main__':
    unittest.main()
