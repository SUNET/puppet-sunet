# A class to install and manage Forgejo
class sunet::forgejo (
  String $domain          = 'platform.sunet.se',
  String $interface       = 'ens3',
  String $forgejo_version = '1.18.5-0-rootless',
  String $anubis_version  = 'v1.27.0',
  String $anubis_cookie_expiration = '12h',
  Integer $uid            = '900',
  Integer $gid            = '900',
  Boolean $restic_backup  = true,
) {
  include sunet::packages::rclone
  package { 'duplicity':
    ensure => latest,
  }
  # gitea generate secret INTERNAL_TOKEN
  $internal_token = lookup('internal_token', undef, undef, undef)
  # gitea generate secret JWT_SECRET
  $jwt_secret = lookup('jwt_secret', undef, undef, undef)
  # gitea generate secret JWT_SECRET
  $lfs_jwt_secret = lookup('lfs_jwt_secret', undef, undef, undef)
  # gitea generate secret SECRET_KEY
  $secret_key = lookup('secret_key', undef, undef, undef)
  # SMTP Password from NOC
  $smtp_user = split($domain, '[.]')[0]
  $smtp_password = lookup('smtp_password', undef, undef, undef)

  # S3 credentials from openstack
  $s3_secret_key = lookup('s3_secret_key', undef, undef, undef)
  $s3_access_key = lookup('s3_access_key', undef, undef, undef)
  $s3_host       = lookup('s3_host', undef, undef, 's3.sto4.safedc.net')

  # Compose
  sunet::docker_compose { 'forgejo':
    content          => template('sunet/forgejo/docker-compose.yaml.erb'),
    service_name     => 'forgejo',
    compose_dir      => '/opt',
    compose_filename => 'docker-compose.yaml',
    description      => 'Forgejo Git Services',
  }
  -> sunet::misc::system_user { 'git':
    group => 'git',
    uid   => $uid,
    gid   => $gid,
  }
  # Data directory
  -> file{ '/opt/forgejo/data':
    ensure => directory,
    owner  => 'git',
    group  => 'git',
  }
  # Config directory/file
  -> file{ '/opt/forgejo/config':
    ensure => directory,
    owner  => 'git',
    group  => 'git',
  }
  -> file{ '/opt/forgejo/backups':
    ensure => directory,
    owner  => 'git',
    group  => 'git',
  }
  -> file{ '/opt/forgejo/anubis':
    ensure => directory,
    owner  => 'root',
    group  => 'root',
    mode   => '0755',
  }
  -> file{ '/opt/forgejo/anubis/state':
    ensure => directory,
    owner  => 'git',
    group  => 'git',
    mode   => '0750',
  }
  -> file{ '/opt/forgejo/anubis/botPolicy.yaml':
    ensure  => file,
    content => file('sunet/forgejo/anubis-botPolicy.yaml'),
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
  }
  # Generated once on the host; the content is not managed afterwards.
  -> exec { 'forgejo_anubis_key':
    command  => 'openssl rand -hex 32 > /opt/forgejo/anubis/ed25519.key',
    creates  => '/opt/forgejo/anubis/ed25519.key',
    umask    => '0277',
    provider => shell,
  }
  -> file{ '/opt/forgejo/anubis/ed25519.key':
    ensure => file,
    owner  => 'git',
    group  => 'git',
    mode   => '0400',
  }
  -> file{ ['/opt/forgejo/caddy', '/opt/forgejo/caddy/conf', '/opt/forgejo/caddy/data', '/opt/forgejo/caddy/config']:
    ensure => directory,
    owner  => 'root',
    group  => 'root',
    mode   => '0751',
  }
  -> file{ '/opt/forgejo/caddy/conf/Caddyfile':
    ensure  => file,
    content => template('sunet/forgejo/Caddyfile.erb'),
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
  }
  -> file{ '/opt/forgejo/config/app.ini':
    ensure  => file,
    content => template('sunet/forgejo/app.ini.erb'),
    mode    => '0644',
    owner   => 'git',
    group   => 'git',
  }
  -> file { '/etc/systemd/system/sunet-forgejo.service.d':
    ensure => directory,
    owner  => 'root',
    group  => 'root',
    mode   => '0755',
  }
  -> file { '/etc/systemd/system/sunet-forgejo.service.d/01-execstartpost.conf':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0744',
    content => "[Service]
ExecStartPost=/bin/bash -c 'until docker inspect forgejo | jq .[0].State.Running | grep true ; do sleep 1 && echo -n . ; done'
ExecStartPost=/usr/bin/docker compose -f /opt/forgejo/docker-compose.yaml exec -d forgejo mkdir -p /tmp/gitea\n",
  }
  -> exec { 'forgejo_daemonreload_execstartpost':
  subscribe   => File['/etc/systemd/system/sunet-forgejo.service.d/01-execstartpost.conf'],
  command     => 'systemctl daemon-reload',
  refreshonly => true,
  }
  -> exec { 'forgejo_override_execstartpost':
  subscribe   => File['/etc/systemd/system/sunet-forgejo.service.d/01-execstartpost.conf'],
  command     => 'systemctl restart sunet-forgejo.service',
  refreshonly => true,
  onlyif      => 'systemctl is-active sunet-forgejo.service',
  }
  -> file{ '/root/.rclone.conf':
    ensure  => file,
    content => template('sunet/forgejo/rclone.conf.erb'),
    mode    => '0644',
  }

  # Anubis reads its policy and key at startup; caddy reloads in place.
  exec { 'forgejo_anubis_restart':
    command     => 'docker compose -f /opt/forgejo/docker-compose.yaml restart anubis',
    subscribe   => File['/opt/forgejo/anubis/botPolicy.yaml'],
    refreshonly => true,
    onlyif      => 'docker inspect anubis',
  }
  exec { 'forgejo_caddy_reload':
    command     => 'docker compose -f /opt/forgejo/docker-compose.yaml exec -T caddy caddy reload --config /etc/caddy/Caddyfile',
    subscribe   => File['/opt/forgejo/caddy/conf/Caddyfile'],
    refreshonly => true,
    onlyif      => 'docker inspect caddy',
  }

  if ($restic_backup) {
    sunet::backup::restic::job { 'forgejo_backup':
      paths        => ['/opt/forgejo/backups'],
      minute       => '20',
      hour         => '2',
      keep_daily   => 7,
      keep_monthly => 12,
      keep_yearly  => 10,
      # The key is the filename under the job's pre.d, so the '10-' prefix is what used to
      # be the hook's order parameter. Declaring the hook as part of the job is what lets
      # the job's cron entry depend on it, so cron can no longer fire before the hook that
      # creates /opt/backups exists.
      pre_hooks    => {
        '10-dump'  => { content => template('sunet/forgejo/backup.erb.sh') },
      },
      post_hooks   => {
        '10-cleanup' => { content => "#!/bin/bash\nfind /opt/forgejo/backups/ -mtime +1 -delete\n"  },
      },
    }
  }

  if $::facts['sunet_nftables_enabled'] == 'yes' {
    sunet::nftables::docker_expose { 'forgejo_443_port' :
      iif           => $interface,
      allow_clients => 'any',
      port          => 443,
    }
    sunet::nftables::docker_expose { 'forgejo_22022_port' :
      iif           => $interface,
      allow_clients => 'any',
      port          => 22022,
    }
  } else {
    sunet::misc::ufw_allow { 'forgejo_ports':
      from => 'any',
      port => ['443', '22022'],
    }
  }
}
