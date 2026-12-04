# Rootless Quadlet host. The distribution's useradd allocates subordinate IDs
# for a regular local account. Never replace an existing container store's map.
# Root operators can use bb for the workload user's Podman store and mgr for
# its systemd user manager. From /root, bb starts in the workload user's home.
class sunet::podman2 (
  Pattern[/\A[a-z_][a-z0-9_-]*\z/] $workload_user = 'barnbarn',
  Boolean $lockdown = true,
  Optional[Hash] $debian_repository = undef,
  Boolean $run_podman_cleanup = true,
) {
  if $facts['os']['name'] != 'Debian' or $facts['os']['release']['major'] != '13' or $facts['os']['architecture'] != 'amd64' {
    fail('sunet::podman2 requires Debian 13 amd64')
  }
  if $workload_user != 'barnbarn' {
    fail('The packaged Debian rootless policy requires the locked barnbarn account')
  }
  if !$lockdown {
    fail('sunet::podman2 requires lockdown and a reviewed SELinux image profile for every container')
  }
  $repository = $debian_repository ? {
    undef   => {},
    default => $debian_repository,
  }
  class { 'sunet::podman2::repository':
    * => $repository,
  }
  contain sunet::podman2::selinux
  contain sunet::podman2::lockdown
  contain sunet::podman2::operations
  $account_packages = ['passwd', 'login', 'util-linux']
  $packages = ['uidmap', 'dbus-user-session', 'fuse-overlayfs']
  ensure_packages($account_packages + $packages)
  $home = "/home/${workload_user}"
  group { $workload_user: ensure => present }
  Package[$account_packages] -> Group[$workload_user]
  user { $workload_user:
    ensure     => present,
    gid        => $workload_user,
    groups     => [],
    membership => inclusive,
    home       => $home,
    managehome => true,
    shell      => '/usr/sbin/nologin',
  }
  # Keep a pre-existing password hash locked without replacing it on each run.
  exec { "lock password for ${workload_user}":
    command => ['/usr/sbin/usermod', '--lock', $workload_user],
    unless  => "/usr/bin/getent shadow ${workload_user} | /usr/bin/grep -Eq '^[^:]+:[!*]'",
    require => User[$workload_user],
  }
  file { [$home, "${home}/.config", "${home}/.config/containers", "${home}/.config/containers/systemd"]:
    ensure  => directory,
    owner   => $workload_user,
    group   => $workload_user,
    mode    => '0700',
    require => Exec["lock password for ${workload_user}"],
  }
  exec { "enable linger for ${workload_user}":
    command => "/usr/bin/loginctl enable-linger ${workload_user}",
    creates => "/var/lib/systemd/linger/${workload_user}",
    require => [File[$home], Exec['prepare Debian Podman SELinux host']],
    onlyif  => '/usr/local/libexec/sunet-podman2/debian-host.py ready',
  }

  exec { 'start user manager for barnbarn':
    command => '/usr/bin/systemctl start "user@$(/usr/bin/id -u barnbarn).service"',
    unless  => '/usr/bin/systemctl is-active --quiet "user@$(/usr/bin/id -u barnbarn).service"',
    onlyif  => '/usr/local/libexec/sunet-podman2/debian-host.py ready',
    require => [Exec['enable linger for barnbarn'], Package['dbus-user-session']],
  }
  exec { 'configure Debian Podman rootless policy':
    command => '/usr/local/libexec/sunet-podman2/debian-host.py runtime-apply',
    unless  => '/usr/local/libexec/sunet-podman2/debian-host.py runtime-check',
    onlyif  => '/usr/local/libexec/sunet-podman2/debian-host.py ready',
    timeout => 300,
    require => [Class['sunet::podman2::repository'], Exec['start user manager for barnbarn'],
                File["${home}/.config/containers/systemd"]],
  }

  ['bb', 'mgr'].each |String $command| {
    file { "/usr/local/sbin/${command}":
      ensure  => file,
      owner   => 'root',
      group   => 'root',
      mode    => '0755',
      content => template("sunet/podman2/${command}.erb"),
      require => [Class['sunet::packages::podman'], Exec["enable linger for ${workload_user}"]],
    }
  }
}
