# Debian 13 Podman and SELinux

`sunet::podman2` provisions a **Debian 13 amd64 host** using the public SUNET
Podman packages. Enroll a fresh GRUB-based VM with working SSH/sudo and console
access. AlmaLinux is no longer a supported Podman host in this module.

```puppet
include sunet::podman2
```

This installs all nine runtime packages (Podman, Buildah, Skopeo, common
configuration, crun, conmon, Netavark, Aardvark DNS and passt/pasta), the SELinux
default policy and audit tools, and the locked non-sudo `barnbarn` account.
Puppet enables linger, starts its user manager, installs `bb` and `mgr`, and
invokes the packaged rootless SELinux adaptation after enforcement is ready.
It preserves existing subordinate ID mappings. It does not create an SSH login
or grant sudo to the workload account.

## Repository and updates

The managed APT source is:

```text
Types: deb
URIs: https://platform.sunet.se/api/packages/podman/debian
Suites: trixie
Components: main
Architectures: amd64
Signed-By: /etc/apt/keyrings/forgejo-podman.asc
```

The public repository key is checked into `files/apt/sunet-podman.asc` and
managed by Puppet. It was obtained from
<https://platform.sunet.se/api/packages/podman/debian/repository.key>.
The public-key fingerprint is
`981CC3AD77CB9DEDB29055FD710165D3D3BDA5D9`.
No Forgejo publishing token is needed on hosts. Review a replacement key and
update that file if the repository rotates its signing key. The key applies
only to this APT source. See the [Forgejo Debian registry documentation](https://forgejo.org/docs/latest/user/packages/debian/).

The class replaces the course's `sunet-podman.list` with
`sunet-podman.sources`, avoiding duplicate sources with different signing-key
paths. It also removes the former local candidate/stable channel's APT pin.
No `deb-src` entry is added: this registry publishes binary packages.

By default, Puppet installs the available versions and ensures they remain
installed; it does not request `latest` on every run. Your normal APT updater
can still upgrade them. For controlled rollout, supply **all nine** exact
versions through `sunet::podman2::debian_repository.versions`. Partial version
maps fail compilation. Puppet manages matching APT version preferences.
For example, the Hiera structure is:

```yaml
sunet::podman2::debian_repository:
  versions:
    sunet-podman: '<tested full Debian version>'
    sunet-buildah: '<tested full Debian version>'
    sunet-skopeo: '<tested full Debian version>'
    sunet-containers-common: '<tested full Debian version>'
    sunet-crun: '<tested full Debian version>'
    sunet-conmon: '<tested full Debian version>'
    sunet-netavark: '<tested full Debian version>'
    sunet-aardvark-dns: '<tested full Debian version>'
    sunet-passt: '<tested full Debian version>'
```

Replace the placeholders before use. `uri` and `key_source` may also be
overridden together for a signed mirror. The old `channel` option is gone.
Keep a stopped-VM/store snapshot before a runtime change. Installing an older
package does not reverse a container-storage migration. Package installations
use `--no-remove`: an existing distribution Podman stack must be migrated
explicitly, rather than silently removed during enrollment.

## Activation and reboot boundary

1. On the first Puppet run, install the packages and stage SELinux activation
   with Debian's `selinux-activate`. The initial boot uses the `default` policy
   in permissive mode for labelling. The helper creates `/run/reboot-required`.
   Linger, user-manager startup, runtime enrollment and catalog convergence
   remain gated until SELinux is enforcing.
2. Reboot through the host's normal maintenance process. If the host already
   uses `sunet::updater` with automatic reboot enabled, it consumes that reboot
   request. This class does not change the site's reboot policy or immediately
   reboot a running host. Debian's relabel service performs its own subsequent
   reboot; allow it to finish using the console.
3. The next normal Puppet run checks the loaded policy, audit service and labels
   on systemd, sshd and sudo, enables enforcement and persists it in
   `/etc/selinux/config`. It then configures the workload account's runtime
   policy and boot labels. There is no separate manual policy-install command.

A pending relabel, failed activation reboot, different policy, conflicting
`selinux=0`/`enforcing=0`/`lsm=` boot options, or unsupported bootloader prevents
completion. Correct the reported condition; do not bypass the readiness gate.
The helper never switches an enforcing host to permissive mode. Application
containment tests always require enforcement.

After convergence, as the VM administrator:

```sh
/usr/sbin/getenforce
/usr/bin/sestatus
sudo systemctl is-active auditd
sudo /usr/local/libexec/sunet-podman2/debian-host.py runtime-check
sudo bb info --format 'rootless={{.Host.Security.Rootless}} selinux={{.Host.Security.SELinuxEnabled}}'
sudo mgr is-active default.target
```

Expect `Enforcing`, policy `default`, active services, a zero runtime-check exit,
and `rootless=true selinux=true`. Check SSH and sudo again after reboot.
No separate `sunet-selinux` package is introduced.

## Application lockdown

Enable the existing catalog-controlled application model explicitly:

```puppet
class { 'sunet::podman2':
  lockdown => true,
}
```

Declare applications with `sunet::podman2::container`. The canonical
`files/podman2/images/<image>/<revision>/profile.yaml` and `.cil` files now
contain the Debian policies. Existing profile identifiers such as
`sunet/caddy/1` stay the same. Caddy, Redis, Postgres, Hittade revisions 1/2 and
Invent Receiver revisions 1/2 have Debian policy sources. There is no fallback
to another distribution's policy. Direct unmanaged rootless Quadlets remain
rejected by the catalog validator in lockdown mode.

The converger still qualifies image configuration, executable paths, effective
SELinux permissions and live service configuration. Startup guards and boot
policy checks remain in place. A repository upload or Puppet compilation does
not establish that every application deployment works: exercise the intended
application's positive operations and matching enforcing denials on the target
host before rollout.

## Remove obsolete copies after syncing

The standard profiles were updated in place; keep their `profile.yaml` and
`.cil` files. Remove these redundant directories if your branch received the
earlier dual-distribution layout (they are already removed in this checkout):

```text
files/podman2/images/caddy/1/debian-13/
files/podman2/images/redis/1/debian-13/
files/podman2/images/postgres/1/debian-13/
files/podman2/images/hittade/1/debian-13/
files/podman2/images/hittade/2/debian-13/
files/podman2/images/invent_receiver/1/debian-13/
files/podman2/images/invent_receiver/2/debian-13/
```

Each contained a redundant `profile.yaml` and `.cil`. No other file deletion is
required for the Podman migration. The `files/podman2/__pycache__/` directory
is generated Python cache and can also be deleted; it is now ignored by Git.

## Validation

Run the Python tests on Debian with Puppet, stdlib and concat installed:

```sh
python3 -m unittest discover -s tests/podman2 -v
puppet parser validate manifests/podman2.pp manifests/podman2/*.pp manifests/packages/podman.pp
```

The repository can be applied in a fresh Debian Docker container to verify
signed APT installation and a second run with no changes. Docker cannot
validate the host's SELinux activation/reboot path; that requires a VM.

Validation on 2026-12-04: 15 Python/catalog tests, Puppet parser and lint checks,
and the catalog dependency-cycle check passed. A fresh Debian 13 Docker
container installed all nine published runtime packages; subsequent repository
applies exited 0 with no changes. The final host/runtime readiness checks and
critical executable-label checks passed on the existing enforcing Debian VM.
These checks did not replay the new Puppet activation flow on a blank VM or
retest every application profile end to end.
