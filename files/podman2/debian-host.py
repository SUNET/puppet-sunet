#!/usr/bin/python3
"""Stage Debian SELinux activation; never start workloads before enforcement."""
import hashlib
import os
from pathlib import Path
import platform
import pwd
import re
import subprocess
import sys

CONFIG = Path('/etc/selinux/config')
RELABEL = Path('/.autorelabel')
STATE = Path('/var/lib/sunet-podman-selinux')
BOOT_ID = Path('/proc/sys/kernel/random/boot_id')
CMDLINE = Path('/proc/cmdline')


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def write(path, content):
    if path.exists() and path.read_text() == content:
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + '.new')
    with temporary.open('x') as stream:
        stream.write(content)
    temporary.chmod(0o644)
    temporary.replace(path)


def setting(key):
    matches = re.findall(rf'^{key}=(\S+)\s*$', CONFIG.read_text(), re.M)
    require(len(matches) == 1, f'Expected one {key} entry in {CONFIG}')
    return matches[0]


def set_mode(mode):
    setting('SELINUX')
    require(setting('SELINUXTYPE') == 'default', 'Refusing to replace a different SELinux policy')
    write(CONFIG, re.sub(r'^SELINUX=.*$', f'SELINUX={mode}', CONFIG.read_text(), flags=re.M))


def validate_boot_options():
    options = CMDLINE.read_text().split()
    require('selinux=0' not in options and 'enforcing=0' not in options,
            'Remove selinux=0/enforcing=0 from the boot configuration and reboot first')
    for option in options:
        if option.startswith('lsm='):
            require('selinux' in option[4:].split(','),
                    'The explicit lsm= boot option excludes SELinux; correct it and reboot first')


def ready():
    validate_boot_options()
    return (not RELABEL.exists() and setting('SELINUX') == 'enforcing'
            and setting('SELINUXTYPE') == 'default'
            and run('/usr/sbin/getenforce') == 'Enforcing'
            and re.search(r'^Loaded policy name:\s+default$', run('/usr/bin/sestatus'), re.M) is not None)


def pending():
    receipt = STATE / 'activation-boot-id'
    return (RELABEL.exists() and receipt.exists()
            and receipt.read_text() == BOOT_ID.read_text())


def request_reboot():
    Path('/run/reboot-required').touch(exist_ok=True)
    packages = Path('/run/reboot-required.pkgs')
    lines = packages.read_text().splitlines() if packages.exists() else []
    if 'sunet-podman-selinux' not in lines:
        write(packages, '\n'.join(lines + ['sunet-podman-selinux']) + '\n')
    print('SELinux activation pending: reboot through the host reboot policy, '
          'allow the distribution relabel/reboot to finish, then run Puppet again.')


def apply():
    validate_boot_options()
    require(setting('SELINUXTYPE') == 'default', 'Expected the Debian default policy')
    mode = run('/usr/sbin/getenforce')
    if mode == 'Disabled':
        require(Path('/etc/default/grub').is_file(),
                'Automatic activation requires Debian GRUB; configure the bootloader before enrolling this host')
        receipt = STATE / 'activation-boot-id'
        require(not receipt.exists() or receipt.read_text() == BOOT_ID.read_text(),
                'SELinux is still disabled after the activation reboot; inspect GRUB and the console')
        set_mode('permissive')
        if not pending():
            run('/usr/sbin/selinux-activate')
            require(RELABEL.exists(), 'selinux-activate did not schedule filesystem labelling')
            write(receipt, BOOT_ID.read_text())
        request_reboot()
        return
    require(not RELABEL.exists(), 'Filesystem relabelling is pending; reboot before enabling workloads')
    require(re.search(r'^Loaded policy name:\s+default$', run('/usr/bin/sestatus'), re.M),
            'The loaded SELinux policy must be default')
    require(run('/usr/bin/systemctl', 'is-active', 'auditd') == 'active', 'auditd must be active')
    # Do not enable enforcement while these critical host executables are mislabelled.
    run('/usr/sbin/matchpathcon', '-V', '/usr/lib/systemd/systemd', '/usr/sbin/sshd', '/usr/bin/sudo')
    if mode != 'Enforcing':
        run('/usr/sbin/setenforce', '1')
    set_mode('enforcing')
    require(ready(), 'SELinux did not become enforcing')
    print('Debian default SELinux policy is enforcing; rootless runtime enrollment may proceed.')


def runtime_preflight():
    require(ready(), 'SELinux must be ready before rootless runtime enrollment')
    version = run('/usr/bin/dpkg-query', '-W', '-f=${Version}', 'sunet-containers-common')
    run('/usr/bin/dpkg', '--compare-versions', version, 'ge', '0.70.0-6~sunet13.1')
    account = pwd.getpwnam('barnbarn')
    require(account.pw_uid != 0 and account.pw_dir == '/home/barnbarn'
            and account.pw_shell == '/usr/sbin/nologin', 'Unexpected workload identity')
    require(run('/usr/bin/id', '-Gn', 'barnbarn') == 'barnbarn', 'Workload has supplementary groups')
    require(run('/usr/bin/getent', 'shadow', 'barnbarn').split(':')[1].startswith(('!', '*')),
            'Workload password is not locked')
    uid = str(account.pw_uid)
    for name in ('subuid', 'subgid'):
        rows = [line.split(':') for line in Path('/etc', name).read_text().splitlines()]
        require(any(row[0] in ('barnbarn', uid) and int(row[2]) >= 65536 for row in rows),
                f'Missing subordinate ID range in /etc/{name}; preserve existing store mappings')
    return uid


def runtime_check():
    uid = runtime_preflight()
    source = Path('/usr/share/sunet-podman/debian-selinux/runtime.cil.in').read_text()
    policy = source.replace('@UID@', uid)
    target = Path('/etc/selinux/sunet-podman/sunet_podman_rootless.cil')
    if not target.exists() or target.read_text() != policy:
        return False
    rows = [line.split() for line in run('/usr/sbin/semodule', '-lfull', '-m').splitlines()
            if len(line.split()) >= 2 and line.split()[1] == 'sunet_podman_rootless']
    expected = ['400', 'sunet_podman_rootless', 'cil', 'sha256:' + hashlib.sha256(policy.encode()).hexdigest()]
    if rows != [expected]:
        return False
    expected_files = {
        Path('/etc/containers/containers.conf.d/80-sunet-selinux.conf'):
            '[engine]\nconmon_path = ["/usr/libexec/sunet-podman/conmon-rootless"]\n',
        Path(f'/etc/systemd/system/user@{uid}.service.d/50-sunet-selinux.conf'):
            '[Unit]\nWants=network-online.target\nAfter=network-online.target\n'
            '[Service]\nEnvironment=XDG_RUNTIME_DIR=/run/user/%i\n'
            'ExecStartPre=/usr/libexec/sunet-podman/prepare-runtime\n',
    }
    if any(not path.exists() or path.read_text() != text for path, text in expected_files.items()):
        return False
    for name in ('containers', 'libpod', 'crun', 'netns'):
        path = f'/run/user/{uid}/{name}'
        if ':container_user_runtime_t:' not in run('/usr/sbin/matchpathcon', '-n', path):
            return False
        if not Path(path).is_dir() or ':container_user_runtime_t:' not in run('/usr/bin/stat', '-c', '%C', path):
            return False
    return True


def main():
    require(os.geteuid() == 0, 'Run as root')
    os_info = platform.freedesktop_os_release()
    require(os_info.get('ID') == 'debian' and os_info.get('VERSION_ID') == '13'
            and platform.machine() == 'x86_64', 'Only Debian 13 amd64 is supported')
    require(len(sys.argv) == 2, 'Usage: debian-host.py apply|check|ready|runtime-check|runtime-apply')
    mode = sys.argv[1]
    if mode == 'apply':
        apply()
        return True
    if mode == 'check':
        validate_boot_options()
        # Avoid repeated relabel scheduling and repeated changes before a reboot.
        return ready() or (pending() and setting('SELINUXTYPE') == 'default'
                           and setting('SELINUX') == 'permissive')
    if mode == 'ready':
        return ready()
    if mode == 'runtime-check':
        return runtime_check()
    if mode == 'runtime-apply':
        runtime_preflight()
        run('/usr/libexec/sunet-podman/configure-runtime')
        require(runtime_check(), 'Packaged runtime enrollment did not pass verification')
        return True
    raise ValueError('Usage: debian-host.py apply|check|ready|runtime-check|runtime-apply')


if __name__ == '__main__':
    try:
        sys.exit(0 if main() else 1)
    except (ValueError, OSError, KeyError, subprocess.CalledProcessError) as exc:
        print(f'podman2 Debian host: {exc}', file=sys.stderr)
        sys.exit(1)
