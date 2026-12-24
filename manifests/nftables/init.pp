# Setup nftables on a host
class sunet::nftables::init(
  Boolean $default_log = true,
  Boolean $enabled     = true,
) {
    package { 'nftables':
        ensure => 'present',
    }

    file { '/etc/nftables/':
        ensure => 'directory',
    }
    if ($enabled) {
      $service = 'running'
    } else {
      $service = 'stopped'
    }

    file { '/etc/nftables/conf.d/':
        ensure => 'directory',
        owner  => 'root',
        group  => 'root',
        mode   => '0644',
        source => 'puppet:///modules/sunet/nftables/nftables-conf.d-empty',
        notify => Service['nftables'],
    }

    if ($default_log) {
      file { '/etc/ulogd.conf':
        ensure  => 'file',
        owner   => 'root',
        group   => 'root',
        mode    => '0600',
        content => template('sunet/nftables/ulogd.conf.erb'),
        before  => Class['sunet::packages::ulogd2'],
        notify  => Service['ulogd2'],
      }

      include sunet::packages::ulogd2

      service { 'ulogd2':
        ensure  => 'running',
        enable  => true,
        require => Class['sunet::packages::ulogd2'],
      }

      file { '/etc/nftables/conf.d/999-log.nft':
        ensure => 'present',
        mode   => '0644',
        source => 'puppet:///modules/sunet/nftables/999-log.nft',
        notify => Service['nftables'],
      }
    }

    file { '/etc/nftables.conf':
        ensure => 'present',
        mode   => '0755',
        source => 'puppet:///modules/sunet/nftables/nftables.conf',
        notify => Service['nftables'],
    }

    service { 'nftables':
        ensure => $service,
        enable => $enabled,
    }
}
