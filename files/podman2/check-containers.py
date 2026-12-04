#!/usr/bin/python3
"""Read-only NRPE check of the expected catalog in barnbarn's Podman store."""

import json
from pathlib import Path
import re
import subprocess
import sys

CATALOG = Path('/etc/sunet-podman2/catalog')
BASE = Path('/var/lib/sunet-podman2')
HOST = '/usr/local/libexec/sunet-podman2/debian-host.py'
BB = '/usr/local/sbin/bb'
MGR = '/usr/local/sbin/mgr'


def output(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.PIPE, timeout=15).strip()


def check():
    records = [json.loads(line) for line in CATALOG.read_text().splitlines() if line.strip()]
    names = [r['name'] for r in records]
    if len(set(names)) != len(names) or any(not re.fullmatch(r'[a-z][a-z0-9-]*', n) for n in names):
        raise ValueError('invalid container catalog')
    output(HOST, 'runtime-check')
    if not records:
        return 3, 'UNKNOWN: No containers specified'
    states = output(MGR, 'is-active', *(name + '.service' for name in names)).splitlines()
    if len(states) != len(names):
        raise ValueError('incomplete systemd status')
    # Inspect the expected names, including stopped containers. Missing ones make
    # Podman fail, rather than disappearing from the set of things monitored.
    inspected = json.loads(output(BB, 'container', 'inspect', *names))
    containers = {c['Name'].lstrip('/'): c for c in inspected}
    critical, warning = [], []
    for r, state in zip(records, states):
        name = r['name']
        receipt = BASE / 'active' / (name + '.json')
        if not receipt.is_file():
            critical.append(f'{name}: no qualified release')
            continue
        if (BASE / 'operator-holds' / name).exists() or (BASE / 'holds' / name / 'failed').exists():
            critical.append(f'{name}: on operator hold')
            continue
        c = containers.get(name)
        if not c or not c['State']['Running'] or state != 'active':
            critical.append(f'{name}: not running')
            continue
        release = json.loads(receipt.read_text())
        expected = release['domain'] + ':' + release['level']
        if (c['Image'].removeprefix('sha256:') != release['image'].removeprefix('sha256:')
                or c.get('ProcessLabel', '').split(':', 2)[-1] != expected):
            critical.append(f'{name}: image or SELinux label differs from qualified release')
        health = (c['State'].get('Health') or {}).get('Status', '')
        if health == 'unhealthy':
            critical.append(f'{name}: unhealthy')
        elif health and health != 'healthy':
            warning.append(f'{name}: health {health}')
    if critical:
        return 2, 'CRITICAL: ' + '; '.join(critical + warning)
    if warning:
        return 1, 'WARNING: ' + '; '.join(warning)
    return 0, f'OK: {len(records)} qualified Podman containers running'


def main():
    if len(sys.argv) != 1:
        print('UNKNOWN: this check takes no arguments')
        return 3
    try:
        status, message = check()
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        # Do not print container inspect output: it can contain environment secrets.
        status, message = 2, 'CRITICAL: unable to verify Podman catalog, runtime or containers'
    print(message)
    return status


if __name__ == '__main__':
    sys.exit(main())
