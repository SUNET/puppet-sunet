# Install an AppArmor profile from $source and (re)load it when it changes.
#
# @param source Path or Puppet URL of the profile.
define sunet::apparmor::profile(
  String $source,
) {
  include sunet::apparmor

  $profile = "${sunet::apparmor::apparmor_d}/${name}"

  file { $profile:
    source  => $source,
    require => Class['sunet::apparmor'],
    notify  => Exec["aa-enable-${name}"],
  }

  file { "${sunet::apparmor::apparmor_d}/disable/${name}":
    ensure => absent,
    notify => Exec["aa-enable-${name}"],
  }

  exec { "aa-enable-${name}":
    command     => "apparmor_parser -r -T -W ${profile}",
    path        => '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
    refreshonly => true,
  }
}
