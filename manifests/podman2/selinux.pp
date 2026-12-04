# Activation is staged across the normal host reboot and subsequent Puppet run.
class sunet::podman2::selinux {
  if $facts['os']['name'] != 'Debian' or $facts['os']['release']['major'] != '13' or $facts['os']['architecture'] != 'amd64' {
    fail('SUNET Podman SELinux setup requires Debian 13 amd64')
  }
  $packages = ['selinux-basics', 'selinux-policy-default', 'selinux-utils',
              'policycoreutils', 'policycoreutils-python-utils', 'auditd',
              'setools', 'python3-setools', 'python3-yaml', 'secilc']
  ensure_packages($packages)
  ensure_resource('file', '/usr/local/libexec', {
    'ensure' => 'directory', 'owner' => 'root', 'group' => 'root', 'mode' => '0755',
  })
  file { '/usr/local/libexec/sunet-podman2':
    ensure => directory,
    owner  => 'root',
    group  => 'root',
    mode   => '0755',
  }
  file { '/usr/local/libexec/sunet-podman2/debian-host.py':
    source  => 'puppet:///modules/sunet/podman2/debian-host.py',
    owner   => 'root',
    group   => 'root',
    mode    => '0755',
    require => File['/usr/local/libexec/sunet-podman2'],
  }
  service { 'auditd':
    ensure  => running,
    enable  => true,
    require => Package['auditd'],
  }
  exec { 'prepare Debian Podman SELinux host':
    command   => '/usr/local/libexec/sunet-podman2/debian-host.py apply',
    unless    => '/usr/local/libexec/sunet-podman2/debian-host.py check',
    timeout   => 300,
    logoutput => true,
    require   => [Package[$packages], Service['auditd'], File['/usr/local/libexec/sunet-podman2/debian-host.py']],
  }
}
