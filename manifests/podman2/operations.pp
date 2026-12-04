# Preserve the host monitoring entry point while checking the rootless catalog.
class sunet::podman2::operations {
  file { '/usr/local/bin/check_podman_containers':
    ensure => file,
    owner  => 'root',
    group  => 'root',
    mode   => '0755',
    source => 'puppet:///modules/sunet/podman2/check-containers.py',
  }
  if $facts['sunet_has_nrpe_d'] == 'yes' {
    $nrpe_commands = @("COMMANDS")
      command[check_docker_containers]=/usr/bin/sudo /usr/local/bin/check_podman_containers
      command[check_podman_containers]=/usr/bin/sudo /usr/local/bin/check_podman_containers
      | COMMANDS
    file { '/etc/sudoers.d/nrpe_dockerhost_checks':
      ensure  => file,
      owner   => 'root',
      group   => 'root',
      mode    => '0440',
      content => "nagios ALL=(root) NOPASSWD: /usr/local/bin/check_podman_containers \"\"\n",
    }
    file { '/etc/nagios/nrpe.d/sunet_dockerhost_checks.cfg':
      ensure  => file,
      owner   => 'root',
      group   => 'root',
      mode    => '0644',
      content => $nrpe_commands,
      require => [File['/usr/local/bin/check_podman_containers'], File['/etc/sudoers.d/nrpe_dockerhost_checks']],
      notify  => Service['nagios-nrpe-server'],
    }
  }

  file { '/usr/local/libexec/sunet-podman2/cleanup':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0755',
    source  => 'puppet:///modules/sunet/podman2/cleanup',
    require => File['/usr/local/libexec/sunet-podman2'],
  }
  $cleanup_ensure = $sunet::podman2::run_podman_cleanup ? {
    true    => present,
    default => absent,
  }
  sunet::scriptherder::cronjob { 'podman2_cleanup':
    ensure        => $cleanup_ensure,
    cmd           => '/usr/local/libexec/sunet-podman2/cleanup',
    special       => 'daily',
    ok_criteria   => ['exit_status=0', 'max_age=25h'],
    warn_criteria => ['exit_status=0', 'max_age=49h'],
    require       => [File['/usr/local/libexec/sunet-podman2/cleanup'], File['/usr/local/sbin/bb']],
  }
  # A class switch must not leave the old Docker socket cleanup running.
  sunet::scriptherder::cronjob { 'dockerhost_cleanup':
    ensure => absent,
    cmd    => '/bin/true',
  }
  file { '/etc/nftables/conf.d/200-sunet_dockerhost.nft':
    ensure => absent,
  }
  File['/etc/nftables/conf.d/200-sunet_dockerhost.nft'] ~> Service <| title == 'nftables' |>
}
