# Install AppArmor and make sure /etc/apparmor.d/local exists.
#
# Declares the same resources as the deprecated puppet-apparmor module's
# `apparmor` class, so both can be in one catalog during the migration.
class sunet::apparmor {
  $apparmor_d = '/etc/apparmor.d'

  ensure_resource('package', 'apparmor', { ensure => present })
  ensure_resource('service', 'apparmor', { ensure => running })

  ensure_resource('file', 'apparmor.d', {
    ensure  => directory,
    path    => $apparmor_d,
    owner   => 'root',
    group   => 'root',
    mode    => '0755',
    require => Package['apparmor'],
  })

  ensure_resource('file', 'apparmor.d.local', {
    ensure  => directory,
    path    => "${apparmor_d}/local",
    owner   => 'root',
    group   => 'root',
    mode    => '0755',
    require => Package['apparmor'],
  })
}
