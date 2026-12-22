# A class to install and manage ClamAV anti-virus software.
class sunet::clamav (
  String        $minute        = '45',
  String        $hour          = '*/2',
  String        $warn          = '3h',
  String        $crit          = '5h',
  Array[String] $exclude_paths = [
    '^/dev/',
    '^/proc/',
    '^/sys/',
    '^/run/',
    '^/snap/',
    '^/var/snap/',
    '^/var/lib/docker',
    '^/opt/backupmounts',
    '^/var/spool/postfix/',
    '^/etc/cosmos/gnupg/',
  ],
) {

  include sunet::packages::clamav
  include sunet::packages::clamav_daemon
  include sunet::systemd_reload

  file { '/opt/clamav/':
    ensure => directory,
    owner  => 'root',
    group  => 'root',
    mode   => '0755',
  }
  -> file { '/opt/clamav/scan.sh':
    ensure => file,
    owner  => 'root',
    group  => 'root',
    mode   => '0755',
    source => 'puppet:///modules/sunet/clamav/scan.sh',
  }

  file { '/etc/systemd/system/clamav-daemon.service.d':
    ensure => directory,
    owner  => 'root',
    group  => 'root',
    mode   => '0755',
  }
  -> file { '/etc/systemd/system/clamav-daemon.service.d/01-nice.conf':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => "[Service]\nNice=15\n",
    notify  => [Class['sunet::systemd_reload'], Service['clamav-daemon']],
  }

  # freshclam first: clamd will not start without a signature database
  service { 'clamav-freshclam':
    ensure  => running,
    enable  => true,
    require => Class['sunet::packages::clamav'],
  }
  service { 'clamav-daemon':
    ensure  => running,
    enable  => true,
    require => [
      Class['sunet::packages::clamav_daemon'],
      Service['clamav-freshclam'],
      Class['sunet::systemd_reload'],
    ],
  }

  $exclude_paths.each |String $path| {
    file_line { "clamd_exclude_${path}":
      path    => '/etc/clamav/clamd.conf',
      line    => "ExcludePath ${path}",
      require => Class['sunet::packages::clamav_daemon'],
      notify  => Service['clamav-daemon'],
    }
  }

  sunet::scriptherder::cronjob { 'clamav_scan':
    cmd           => '/opt/clamav/scan.sh',
    minute        => $minute,
    hour          => $hour,
    ok_criteria   => ['exit_status=0', "max_age=${warn}"],
    warn_criteria => ['exit_status=0', "max_age=${crit}"],
  }
}
