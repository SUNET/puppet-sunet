# apache2
#
# @param https_only Do not listen on port 80. Only effective with $minimal.
# @param minimal    Manage ports.conf, disable the Debian default site and mod_status,
#                   and hide the server version.
class sunet::apache2(
  Boolean $https_only = false,
  Boolean $minimal    = false,
) {
  ensure_packages(['apache2'])

  service { 'apache2':
    ensure  => 'running',
    enable  => true,
    require => Package['apache2'],
  }

  exec { 'enable TLS':
    command => 'a2enmod ssl',
    creates => '/etc/apache2/mods-enabled/ssl.load',
    notify  => Service['apache2'],
  }

  if $minimal {
    file { '/etc/apache2/ports.conf':
      content => template('sunet/apache2/ports.conf.erb'),
      require => Package['apache2'],
      notify  => Service['apache2'],
    }

    exec { 'disable status module':
      command => 'a2dismod status',
      onlyif  => 'test -L /etc/apache2/mods-enabled/status.conf',
      notify  => Service['apache2'],
    }

    exec { 'disable 000-default':
      command => 'a2dissite 000-default',
      onlyif  => 'test -L /etc/apache2/sites-enabled/000-default.conf',
      notify  => Service['apache2'],
    }

    # Sorts after Debian's security.conf, so these settings win.
    file { '/etc/apache2/conf-available/sunet-minimal.conf':
      content => "ServerTokens Prod\nServerSignature Off\n",
      require => Package['apache2'],
    }

    -> exec { 'enable sunet-minimal conf':
      command => 'a2enconf sunet-minimal',
      creates => '/etc/apache2/conf-enabled/sunet-minimal.conf',
      notify  => Service['apache2'],
    }
  }
}
