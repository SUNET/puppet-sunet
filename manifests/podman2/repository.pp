# Signed public Forgejo registry. Optional pins must cover the complete stack.
class sunet::podman2::repository (
  Pattern[/\Ahttps:\/\/[A-Za-z0-9._:\/-]+\z/] $uri = 'https://platform.sunet.se/api/packages/podman/debian',
  String[1] $key_source = 'puppet:///modules/sunet/apt/sunet-podman.asc',
  Hash[String[1], Pattern[/\A[0-9][A-Za-z0-9.+~\-]*\z/]] $versions = {},
) {
  if $facts['os']['name'] != 'Debian' or $facts['os']['release']['major'] != '13' or $facts['os']['architecture'] != 'amd64' {
    fail('The SUNET Podman APT repository requires Debian 13 amd64')
  }
  $stack = ['sunet-podman', 'sunet-netavark', 'sunet-aardvark-dns', 'sunet-passt',
            'sunet-conmon', 'sunet-crun', 'sunet-buildah', 'sunet-skopeo', 'sunet-containers-common']
  if $versions != {} and sort(keys($versions)) != sort($stack) {
    fail('Pin every SUNET Podman stack package or leave versions empty')
  }
  ensure_packages(['ca-certificates'])
  ensure_resource('file', '/etc/apt/keyrings', {
    'ensure' => 'directory', 'owner' => 'root', 'group' => 'root', 'mode' => '0755',
  })
  file { '/etc/apt/keyrings/forgejo-podman.asc':
    ensure  => file,
    source  => $key_source,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    require => [File['/etc/apt/keyrings'], Package['ca-certificates']],
    notify  => Exec['refresh sunet podman apt metadata'],
  }
  $source_content = @("SOURCE")
    Types: deb
    URIs: ${uri}
    Suites: trixie
    Components: main
    Architectures: amd64
    Signed-By: /etc/apt/keyrings/forgejo-podman.asc
    | SOURCE
  # Replace the course's one-line source with this single managed definition.
  file { '/etc/apt/sources.list.d/sunet-podman.list':
    ensure => absent,
    notify => Exec['refresh sunet podman apt metadata'],
  }
  file { '/etc/apt/sources.list.d/sunet-podman.sources':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => $source_content,
    require => File['/etc/apt/keyrings/forgejo-podman.asc'],
    notify  => Exec['refresh sunet podman apt metadata'],
  }
  if $versions == {} {
    # The former local channel used a different Release Origin; remove its pin.
    file { '/etc/apt/preferences.d/sunet-podman':
      ensure => absent,
      notify => Exec['refresh sunet podman apt metadata'],
    }
  } else {
    $pins = $stack.map |$name| {
      "Package: ${name}\nPin: version ${versions[$name]}\nPin-Priority: 990\n"
    }
    file { '/etc/apt/preferences.d/sunet-podman':
      ensure  => file,
      owner   => 'root',
      group   => 'root',
      mode    => '0644',
      content => join($pins, "\n"),
      notify  => Exec['refresh sunet podman apt metadata'],
    }
  }
  exec { 'refresh sunet podman apt metadata':
    command     => '/usr/bin/apt-get update -o APT::Update::Error-Mode=any',
    refreshonly => true,
    timeout     => 300,
    require     => [Package['ca-certificates'], File['/etc/apt/sources.list.d/sunet-podman.sources'],
                    File['/etc/apt/sources.list.d/sunet-podman.list'], File['/etc/apt/preferences.d/sunet-podman']],
  }
  $podman_version = $versions ? {
    {}      => 'installed',
    default => $versions['sunet-podman'],
  }
  class { 'sunet::packages::podman':
    package_name    => 'sunet-podman',
    package_version => $podman_version,
    install_options => ['--no-remove'],
    require         => Exec['refresh sunet podman apt metadata'],
  }
  ($stack - ['sunet-podman']).each |$name| {
    $version = $versions ? {
      {}      => 'installed',
      default => $versions[$name],
    }
    package { $name:
      ensure          => $version,
      install_options => ['--no-remove'],
      require         => Exec['refresh sunet podman apt metadata'],
    }
  }
}
