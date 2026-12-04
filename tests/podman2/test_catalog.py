"""Compile real Puppet catalogs: packages, ordering, platform and profile selection."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
import yaml

ROOT = Path(__file__).resolve().parents[2]


@unittest.skipUnless(shutil.which('puppet'), 'Puppet and its stdlib/concat modules are required')
class Catalog(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.modulepath = Path(cls.tmp.name)
        (cls.modulepath / 'sunet').symlink_to(ROOT)
        cls.base = cls.compile('include sunet::podman2')
        cls.lockdown = cls.compile("class { 'sunet::podman2': lockdown => true }")

    @classmethod
    def command(cls, code, env=None):
        return subprocess.run(['puppet', 'catalog', 'compile', '--modulepath',
                               f'{cls.modulepath}:/usr/share/puppet/modules',
                               '--code', code, '--render-as', 'json', '--color', 'false'],
                              capture_output=True, text=True, env=env, timeout=60)

    @classmethod
    def compile(cls, code):
        result = cls.command(code)
        if result.returncode:
            raise AssertionError(result.stdout + result.stderr)
        return json.loads(result.stdout[result.stdout.index('{'):])

    @staticmethod
    def resource(catalog, kind, title):
        return next(r['parameters'] for r in catalog['resources'] if r['type'] == kind and r['title'] == title)

    def test_public_registry_and_complete_stack(self):
        source = self.resource(self.base, 'File', '/etc/apt/sources.list.d/sunet-podman.sources')['content']
        self.assertIn('URIs: https://platform.sunet.se/api/packages/podman/debian\n', source)
        self.assertIn('Suites: trixie\n', source)
        self.assertIn('Signed-By: /etc/apt/keyrings/forgejo-podman.asc', source)
        self.assertNotIn('deb-src', source)
        packages = {r.get('parameters', {}).get('name', r['title']) for r in self.base['resources']
                    if r['type'] == 'Package'}
        self.assertEqual({p for p in packages if p.startswith('sunet-')}, {
            'sunet-podman', 'sunet-buildah', 'sunet-skopeo', 'sunet-containers-common',
            'sunet-crun', 'sunet-conmon', 'sunet-netavark', 'sunet-aardvark-dns', 'sunet-passt'})
        self.assertFalse(packages & {'podman', 'passt', 'container-selinux', 'skopeo'})

    def test_startup_is_gated_and_policy_precedes_application(self):
        for title in ('enable linger for barnbarn', 'start user manager for barnbarn',
                      'configure Debian Podman rootless policy'):
            self.assertTrue(self.resource(self.base, 'Exec', title)['onlyif'].endswith(' ready'))
        qualify = self.resource(self.lockdown, 'Exec', 'qualify rootless podman2 releases')
        self.assertTrue(qualify['onlyif'].endswith(' runtime-check'))
        self.assertIn('Exec[configure Debian Podman rootless policy]', qualify['require'])
        self.assertEqual(self.resource(self.base, 'User', 'barnbarn')['shell'], '/usr/sbin/nologin')

    def test_partial_pins_are_rejected(self):
        result = self.command("class { 'sunet::podman2': debian_repository => {'versions' => {'sunet-podman' => '6.2.1-1'}} }")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Pin every SUNET Podman', result.stderr + result.stdout)

    def test_other_accounts_are_rejected(self):
        result = self.command("class { 'sunet::podman2': workload_user => 'another' }")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('locked barnbarn account', result.stderr + result.stdout)

    def test_other_distributions_are_rejected(self):
        facts = self.modulepath / 'testfacts'
        facts.mkdir(exist_ok=True)
        (facts / 'os.rb').write_text("Facter.add(:os) do\n  has_weight 1000000\n  setcode do\n"
                                    "    {'name'=>'AlmaLinux', 'family'=>'RedHat', 'architecture'=>'x86_64', 'release'=>{'major'=>'10'}}\n"
                                    "  end\nend\n")
        result = self.command('include sunet::podman2', dict(os.environ, FACTERLIB=str(facts)))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('requires Debian 13 amd64', result.stderr + result.stdout)

    def test_all_standard_profiles_load_debian_policy(self):
        code = "class { 'sunet::podman2': lockdown => true }\n"
        profiles = ['caddy/1', 'redis/1', 'postgres/1', 'hittade/1', 'hittade/2',
                    'invent_receiver/1', 'invent_receiver/2', 'nextcloud/1',
                    'proxysql/1', 'mariadb/1', 'haproxy/1']
        for i, profile in enumerate(profiles):
            spec = yaml.safe_load((ROOT / 'files/podman2/images' / profile / 'profile.yaml').read_text())
            bindings = ', '.join(f"'{key}' => {{'path' => '/var/lib/sunet-podman2/data/app-{i}/{key}', "
                                 f"'level' => 's0:c{800+i*2},c{801+i*2}'}}" for key in spec['datasets'])
            code += (f"sunet::podman2::container {{ 'app-{i}': profile => 'sunet/{profile}', "
                     f"quadlet => '[Container]', level => 's0:c{800+i*2},c{801+i*2}', "
                     f"bindings => {{{bindings}}} }}\n")
        catalog = self.compile(code)
        for i, profile in enumerate(profiles):
            fragment = self.resource(catalog, 'Concat::Fragment', f'podman2 container app-{i}')
            record = json.loads(fragment['content'])
            self.assertEqual(record['source'], 'sunet/' + profile)
            self.assertNotIn('container_runtime_domain', record['cil'])
            self.assertIn('container_engine_domain', record['cil'])

    def test_profiles_are_mandatory_by_default(self):
        self.resource(self.base, 'Exec', 'qualify rootless podman2 releases')
        result = self.command("class { 'sunet::podman2': lockdown => false }")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('requires lockdown', result.stdout + result.stderr)

    @unittest.skipUnless(Path('/usr/share/puppet/modules/apt').exists(), 'Puppet apt module is required')
    def test_dockerhost2_hosts_keep_docker_behavior(self):
        catalog = self.compile("service { 'nftables': ensure => running }\ninclude sunet::dockerhost2")
        self.assertEqual(self.resource(catalog, 'Package', 'docker-ce')['ensure'], 'installed')
        cleanup = self.resource(catalog, 'Cron', 'dockerhost_cleanup')
        self.assertIn('docker run --rm -v /var/run/docker.sock:', cleanup['command'])
        self.assertNotEqual(cleanup.get('ensure'), 'absent')
        rules = self.resource(catalog, 'File', '/etc/nftables/conf.d/200-sunet_dockerhost.nft')
        self.assertIn('iifname docker0', rules['content'])
        for resource in catalog['resources']:
            self.assertNotIn('podman2', resource['title'].lower())
            self.assertNotIn('check_podman_containers', resource['title'])

    def test_unmanaged_units_are_rejected_in_either_declaration_order(self):
        for path in ('/home/barnbarn/.config/containers/systemd/app.container',
                     '/etc/containers/systemd/users/1001/app.container',
                     '/etc/containers/systemd/app.container',
                     '/etc/systemd/system/app.service',
                     '/home/barnbarn/.config/systemd/user/app.service.d/override.conf'):
            unit = f"file {{ '{path}': content => 'ExecStart=/usr/bin/podman run example' }}"
            for code in ('include sunet::podman2\n' + unit, unit + '\ninclude sunet::podman2'):
                with self.subTest(path=path, code=code):
                    result = self.command(code)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn('Use sunet::podman2::container', result.stdout + result.stderr)

    def test_legacy_compose_is_rejected(self):
        result = self.command("include sunet::podman2\nsunet::podman_compose_service { 'old': "
                              "compose_file => '/opt/old.yml', description => 'old' }")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Convert Sunet::Podman_compose_service', result.stdout + result.stderr)

    def test_image_requirements_fail_during_compilation(self):
        module = self.modulepath / 'testprofile/files/podman2/images/app/1'
        module.mkdir(parents=True, exist_ok=True)
        profile = yaml.safe_load((ROOT / 'files/podman2/images/redis/1/profile.yaml').read_text())
        source = ROOT / 'files/podman2/images/redis/1' / (profile['module'] + '.cil')
        cil = module / source.name
        code = ("sunet::podman2::container { 'app': profile => 'testprofile/app/1', "
                "quadlet => '[Container]', level => 's0:c800,c801', "
                "bindings => {'data' => {'path' => '/var/lib/sunet-podman2/data/app', 'level' => 's0:c800,c801'}} }")
        for key in ('startup', 'checks', 'executables', 'unit_contract', 'domain'):
            with self.subTest(key=key):
                incomplete = {k: v for k, v in profile.items() if k != key}
                (module / 'profile.yaml').write_text(yaml.safe_dump(incomplete))
                cil.write_text(source.read_text())
                result = self.command(code)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('Image profile testprofile/app/1: ' + key, result.stdout + result.stderr)
        (module / 'profile.yaml').write_text(yaml.safe_dump(profile))
        for policy in ('', None):
            with self.subTest(policy=policy):
                if policy is None:
                    cil.unlink()
                else:
                    cil.write_text(policy)
                result = self.command(code)
                self.assertNotEqual(result.returncode, 0)
        cil.write_text(source.read_text())
        result = self.command(code.replace("'data' =>", "'wrong' =>"))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('dataset bindings', result.stdout + result.stderr)
        self.compile(code)

    def test_nrpe_keeps_existing_command_and_cleanup_can_be_disabled(self):
        facts = self.modulepath / 'nrpefacts'
        facts.mkdir(exist_ok=True)
        (facts / 'nrpe.rb').write_text("Facter.add(:sunet_has_nrpe_d) do\n  has_weight 1000000\n"
                                      "  setcode { 'yes' }\nend\n")
        result = self.command("class { 'sunet::podman2': run_podman_cleanup => false }\n"
                              "service { ['nagios-nrpe-server', 'nftables']: ensure => running }",
                              dict(os.environ, FACTERLIB=str(facts)))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        catalog = json.loads(result.stdout[result.stdout.index('{'):])
        nrpe = self.resource(catalog, 'File', '/etc/nagios/nrpe.d/sunet_dockerhost_checks.cfg')
        self.assertIn('command[check_docker_containers]=/usr/bin/sudo /usr/local/bin/check_podman_containers',
                      nrpe['content'])
        sudo = self.resource(catalog, 'File', '/etc/sudoers.d/nrpe_dockerhost_checks')['content']
        self.assertIn('check_podman_containers ""', sudo)
        self.assertNotIn('/usr/local/sbin/bb', sudo)
        self.assertEqual(self.resource(catalog, 'Cron', 'podman2_cleanup')['ensure'], 'absent')
        self.assertEqual(self.resource(self.base, 'Cron', 'podman2_cleanup')['ensure'], 'present')
        self.assertEqual(self.resource(self.base, 'Cron', 'dockerhost_cleanup')['ensure'], 'absent')
        self.assertEqual(self.resource(catalog, 'File', '/etc/nftables/conf.d/200-sunet_dockerhost.nft')['ensure'],
                         'absent')


if __name__ == '__main__':
    unittest.main()
