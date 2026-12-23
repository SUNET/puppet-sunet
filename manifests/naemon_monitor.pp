# @summary Run naemon with Thruk.
# @param receive_otel                     Feature flag to enable the LGTM stack
# @param otel_retention                   Number of hours to keep logs, metrics and traces, defaults to 3 months
# @param naemon_automatic_repo_hosts      Option to skip the automatic monitoring of hosts in the ops-repo where the server resides
# @param grafana_log_level                Configure grafana log level: debug, info, warn, error
# @param grafana_visual_refresh           Try out Grafana's new visual UI (public preview, requires grafana_tag 13.3 or newer)
# @param mimir_log_level                  Configure mimir log level: debug, info, warn, error

class sunet::naemon_monitor (
  String $domain,
  String $pull_policy                    = 'missing',
  Enum['acme-c','acme-d'] $acme_protocol = 'acme-c',
  Boolean $enable_nocsection             = false,
  String $influx_password                = lookup('influx_password', String, undef, ''),
  String $naemon_image                   = 'docker.sunet.se/naemon',
  String $naemon_tag                     = 'latest',
  Array $naemon_extra_volumes            = [],
  Array $thruk_extra_volumes             = [],
  Array $resolvers                       = [],
  String $thruk_image                    = 'docker.sunet.se/thruk',
  String $thruk_tag                      = 'latest',
  Array $thruk_admins                    = ['placeholder'],
  Array $thruk_users                     = [],
  Array[String] $thruk_allow_clients     = ['any'],
  String $influxdb_tag                   = '1.8',
  String $histou_image                   = 'docker.sunet.se/histou',
  String $histou_tag                     = 'latest',
  String $nagflux_image                  = 'docker.sunet.se/nagflux',
  String $nagflux_tag                    = 'latest',
  String $grafana_tag                    = '12.1.1',
  String $grafana_default_role           = 'Viewer',
  Boolean $grafana_visual_refresh        = false,
  Enum[
    'debug',
    'info',
    'warn',
    'error'
  ] $grafana_log_level                   = 'info',
  String $loki_tag                       = '3.5.7',
  String $mimir_tag                      = '2.17.1',
  Enum[
    'debug',
    'info',
    'warn',
    'error'
  ] $mimir_log_level                     = 'info',
  Array[String] $mimir_extra_flags       = [],
  String $tempo_tag                      = '2.9.0',
  String $alloy_tag                      = 'v1.11.2',
  Hash $manual_hosts                     = {},
  Hash $additional_entities              = {},
  Hash $regexp_based_groups              = {
        'prod' => '.*-prod-.*',
        'test' => '.*-test-.*',
        'lab' => '.*-lab-.*',
        'qa' => '.*-qa-.*',
  },
  String $nrpe_group                     = 'nrpe',
  String $interface                      = 'ens3',
  Array $exclude_hosts                   = [],
  Boolean $naemon_automatic_repo_hosts   = true,
  Optional[String] $default_host_group   = undef,
  Array[Optional[String]] $optout_checks = [],
  Optional[Boolean] $receive_otel        = false,
  String $otel_retention                 = '2232h',
  Boolean $nsca                          = false,
) {
  include sunet::systemd_reload

  # Only the image built from github.com/SUNET (platform.sunet.se/platform/thruk)
  # has the user access control (allowed users file and reload-access.sh).
  # Older images ignore it, and the new image lets nobody in without the file,
  # so this is derived from the image rather than being a separate setting.
  $thruk_access_control = $thruk_image =~ /^platform\.sunet\.se\/platform\/thruk$/

  # Tempo 3.1+ drops the compactor, opencensus and local-blocks; the template branches on this.
  # 'latest' is treated as 3.x. A leading 'v' is ignored.
  $tempo_version    = regsubst($tempo_tag, '^v', '')
  $tempo_v3_1_plus  = $tempo_version == 'latest' or (
    $tempo_version =~ /^\d+(\.\d+)*/ and versioncmp($tempo_version, '3.1') >= 0
  )

  # Grafana 13+ disables scripted dashboards (used by Histou) by default and no
  # longer converts the removed "graph" panel type; grafana.ini and histou.js branch on this.
  # 'latest' is treated as 13.x. A leading 'v' is ignored.
  $grafana_version = regsubst($grafana_tag, '^v', '')
  $grafana_v13_plus = $grafana_version == 'latest' or (
    $grafana_version =~ /^\d+(\.\d+)*/ and versioncmp($grafana_version, '13') >= 0
  )

  # The influxdb 1.13+ images run as the unprivileged influxdb user (1500:1500)
  # instead of root, and fail with "permission denied" on root-owned data.
  $influxdb_runs_as_user = $influxdb_tag =~ /^\d+(\.\d+)*/ and
    versioncmp($influxdb_tag, '1.13') >= 0 and versioncmp($influxdb_tag, '2') < 0

  if $influxdb_runs_as_user {
    # Also covers fresh hosts, where Docker would otherwise create the bind mount as root.
    file { '/var/lib/influxdb':
      ensure => directory,
      owner  => '1500',
      group  => '1500',
      mode   => '0755',
    }
    # Hand existing data over to the influxdb user. Runs only when something
    # isn't owned by 1500, so it's a no-op once fixed.
    exec { 'influxdb-chown-data':
      command  => 'chown -R 1500:1500 /var/lib/influxdb',
      onlyif   => 'find /var/lib/influxdb ! -user 1500 -print -quit | grep -q .',
      path     => ['/usr/bin', '/bin'],
      provider => shell,
      require  => File['/var/lib/influxdb'],
      before   => Sunet::Docker_compose['naemon_monitor'],
    }
  }

  $naemon_container = $::facts['dockerhost2'] ? {
    'yes' => 'naemon_monitor-naemon-1',
    default => 'naemon_monitor_naemon_1',
  }

  if $::facts['sunet_nftables_enabled'] == 'yes' {
    sunet::nftables::docker_expose { 'allow_http' :
      iif           => $interface,
      allow_clients => $thruk_allow_clients,
      port          => 80,
    }
    sunet::nftables::docker_expose { 'allow_https' :
      iif           => $interface,
      allow_clients => $thruk_allow_clients,
      port          => 443,
    }
    if $receive_otel {
      sunet::nftables::docker_expose { 'allow_otel_grpc' :
        iif           => $interface,
        allow_clients => 'any',
        port          => 4317,
      }
      sunet::nftables::docker_expose { 'allow_otel_http' :
        iif           => $interface,
        allow_clients => 'any',
        port          => 4318,
      }
    }
  } else {
    sunet::misc::ufw_allow { 'allow-http':
      from => 'any',
      port => '80',
    }
    sunet::misc::ufw_allow { 'allow-https':
      from => 'any',
      port => '443',
    }
    if $receive_otel {
      sunet::misc::ufw_allow { 'allow-otel-grpc':
        from => 'any',
        port => '4317',
      }
      sunet::misc::ufw_allow { 'allow-otel-http':
        from => 'any',
        port => '4318',
      }
    }
  }

  if $acme_protocol == 'acme-c' {
    class { 'sunet::dehydrated::client': domain => $domain, ssl_links => true }
  }
  # Add automatic reload of apache on cert renewal for acme-d
  if $acme_protocol == 'acme-d' {
    include sunet::packages::certbot
    file { '/etc/letsencrypt/renewal-hooks/deploy/certbot-acmed-renew-deploy-hook':
      ensure  => 'file',
      mode    => '0755',
      owner   => 'root',
      content => file('sunet/naemon_monitor/certbot-acmed-renew-deploy-hook'),
      before  => Class['sunet::certbot::acmed']
    }
  }

  if lookup('shib_key', undef, undef, undef) != undef {
    sunet::snippets::secret_file { '/opt/naemon_monitor/shib-certs/sp-key.pem':
      hiera_key => 'shib_key',
      owner     => 100,
      group     => 101,
    }
    # assume cert is in cosmos repo (overlay)
  }

  $thruk_admins_string = inline_template('ADMIN_USERS=<%- @thruk_admins.each do |user| -%><%= user %>,<%- end -%>')
  $thruk_users_string = inline_template('READONLY_USERS=<%- @thruk_users.each do |user| -%><%= user %>,<%- end -%>')
  $thruk_env = [$thruk_admins_string, $thruk_users_string]

  # Names or globs (* and ?) that may log in to Thruk, Grafana and histou.
  # The Thruk container applies the file with a graceful Apache reload, so
  # changes need no container restart. An empty file lets nobody in.
  if $thruk_access_control {
    $thruk_access_users = unique($thruk_admins + $thruk_users)
    file { '/opt/naemon_monitor/access':
      ensure => directory,
      owner  => 'root',
      group  => 'root',
      mode   => '0755',
    }
    file { '/opt/naemon_monitor/access/allowed-users.txt':
      ensure  => file,
      owner   => 'root',
      group   => 'root',
      mode    => '0644',
      content => inline_template("<% @thruk_access_users.each do |user| -%><%= user %>\n<% end -%>"),
      require => File['/opt/naemon_monitor/access'],
      notify  => Exec['reload-thruk-access'],
    }
    exec { 'reload-thruk-access':
      command     => '/usr/bin/docker exec naemon_monitor-thruk-1 /usr/local/bin/reload-access.sh',
      onlyif      => '/usr/bin/docker ps -q --filter name=^naemon_monitor-thruk-1$ | /bin/grep -q .',
      provider    => shell,
      refreshonly => true,
    }
  }

  if $influx_password == '' {
    err('ERROR: influx password not set')
  }
  $influx_env = ['INFLUXDB_ADMIN_USER=admin',"INFLUXDB_ADMIN_PASSWORD=${influx_password}", 'INFLUXDB_DB=nagflux', 'INFLUXDB_REPORTING_DISABLED=true']
  $nagflux_env = ["INFLUXDB_ADMIN_PASSWORD=${influx_password}"]

  file { '/etc/systemd/system/sunet-naemon_monitor.service.d/':
    ensure  => directory,
    recurse => true,
  }
  file { '/opt/naemon_monitor/menu_local.conf':
    ensure  => file,
    content => template('sunet/naemon_monitor/menu_local.conf.erb'),
  }

  file { '/etc/systemd/system/sunet-naemon_monitor.service.d/override.conf':
    ensure  => file,
    content => template('sunet/naemon_monitor/service-override.conf.erb'),
    require => File['/etc/systemd/system/sunet-naemon_monitor.service.d/'],
    notify  => Class['sunet::systemd_reload'],
  }

  # Make sure that a user with the name "naemon" is created in the database, with the same password as in Hiera.
  # E.g `CREATE USER naemon IDENTIFIED BY '<something secret>';`
  $check_mariadb_password = lookup('check_mariadb_password', String, undef, 'NOT_SET_IN_HIERA')
  if $check_mariadb_password != 'NOT_SET_IN_HIERA' {
    file { '/opt/naemon_monitor/check_mariadb.cnf':
      ensure  => 'file',
      mode    => '0700',
      owner   => 'root',
      content => inline_template("[client]\nuser=naemon\npassword=<%= @check_mariadb_password %>\n"),
    }
  }

  sunet::docker_compose { 'naemon_monitor':
    content          => template('sunet/naemon_monitor/docker-compose.yml.erb'),
    service_name     => 'naemon_monitor',
    compose_dir      => '/opt/',
    compose_filename => 'docker-compose.yml',
    description      => 'Naemon monitoring (with Thruk)',
    require          => File['/etc/systemd/system/sunet-naemon_monitor.service.d/override.conf'],
  }


  # This section can be removed when the class is run on all machines
  file { '/opt/naemon_monitor/stop-monitor.sh':
    ensure  => absent,
  }

  file { '/etc/logrotate.d/naemon_monitor':
    ensure  => file,
    content => template('sunet/naemon_monitor/logrotate.erb'),
    mode    => '0644',
    group   => 'root',
    owner   => 'root',
  }

  file { '/opt/naemon_monitor/grafana.ini':
    ensure  => file,
    content => template('sunet/naemon_monitor/grafana.ini'),
    mode    => '0644',
    group   => 'root',
    owner   => 'root',
  }
  $histou_js_template = $grafana_v13_plus ? {
    true    => 'sunet/naemon_monitor/histou-grafana13x.js.erb',
    default => 'sunet/naemon_monitor/histou.js',
  }
  file { '/opt/naemon_monitor/histou.js':
    ensure  => file,
    content => template($histou_js_template),
    mode    => '0644',
    group   => 'root',
    owner   => 'root',
  }
  file { '/opt/naemon_monitor/grafana-provisioning':
    ensure => directory,
    mode   => '0644',
    group  => 'root',
    owner  => 'root',
  }
  file { '/opt/naemon_monitor/grafana-provisioning/datasources':
    ensure => directory,
    mode   => '0644',
    group  => 'root',
    owner  => 'root',
  }
  file { '/opt/naemon_monitor/grafana-provisioning/datasources/influxdb.yaml':
    ensure  => file,
    content => template('sunet/naemon_monitor/grafana-provisioning/datasources/influxdb.yaml'),
    mode    => '0644',
    group   => 'root',
    owner   => 'root',
  }
  file { '/opt/naemon_monitor/data':
    ensure => directory,
    owner  => 'www-data',
    mode   => '0644',
    group  => 'root',
  }
  if $receive_otel {
    package { ['sqlite3']: ensure => 'present' }

    # Grafana can only use one group via the apache proxy auth module, so we cheat and make everyone Viewers
    # and admins will be set with the sql below. Admins in thruk_admins are promoted and users that are
    # Admin but no longer listed are demoted to the default role. The built-in "admin" user is never
    # touched, and Editor/Viewer roles set by hand in Grafana are left alone.
    $grafana_admins_sql = join($thruk_admins.map |$user| { "'${regsubst($user, "'", "''", 'G')}'" }, ',')
    $grafana_keep_sql = join(["'admin'", $grafana_admins_sql].filter |$item| { $item != '' }, ',')
    file { '/opt/naemon_monitor/grafana-sync-admins.sql':
      ensure  => file,
      content => @("SQL"),
        UPDATE user SET is_admin=1 WHERE login IN (${grafana_admins_sql});
        UPDATE org_user SET role='Admin'
          WHERE user_id IN (SELECT id FROM user WHERE login IN (${grafana_admins_sql}));
        UPDATE user SET is_admin=0 WHERE is_admin=1 AND login NOT IN (${grafana_keep_sql});
        UPDATE org_user SET role='${grafana_default_role}' WHERE role='Admin'
          AND user_id IN (SELECT id FROM user WHERE login NOT IN (${grafana_keep_sql}));
        | SQL
      mode    => '0644',
      group   => 'root',
      owner   => 'root',
    }
    exec { 'sync-grafana-admins':
      command  => 'sqlite3 /opt/naemon_monitor/grafana/grafana.db < /opt/naemon_monitor/grafana-sync-admins.sql',
      onlyif   => 'test -f /opt/naemon_monitor/grafana/grafana.db',
      provider => shell,
      require  => [Package['sqlite3'], File['/opt/naemon_monitor/grafana-sync-admins.sql']],
    }
    # groups.txt was never mounted into the Thruk container, so it was never used.
    # This can be removed when the class is run on all machines.
    file { '/opt/naemon_monitor/groups.txt':
      ensure => absent,
    }
    file { '/opt/naemon_monitor/grafana-provisioning/datasources/loki.yaml':
      ensure  => file,
      content => template('sunet/naemon_monitor/grafana-provisioning/datasources/loki.yaml'),
      mode    => '0644',
      group   => 'root',
      owner   => 'root',
    }
    file { '/opt/naemon_monitor/grafana-provisioning/datasources/mimir.yaml':
      ensure  => file,
      content => template('sunet/naemon_monitor/grafana-provisioning/datasources/mimir.yaml'),
      mode    => '0644',
      group   => 'root',
      owner   => 'root',
    }
    file { '/opt/naemon_monitor/grafana-provisioning/datasources/tempo.yaml':
      ensure  => file,
      content => template('sunet/naemon_monitor/grafana-provisioning/datasources/tempo.yaml'),
      mode    => '0644',
      group   => 'root',
      owner   => 'root',
    }
    file { '/opt/naemon_monitor/grafana-provisioning/dashboards':
      ensure  => directory,
      source  => 'puppet:///modules/sunet/naemon_monitor/grafana-provisioning/dashboards',
      recurse => true,
      mode    => '0644',
      group   => 'root',
      owner   => 'root',
    }
    file { '/opt/naemon_monitor/loki-server.yaml':
      ensure  => file,
      content => template('sunet/naemon_monitor/loki-server.yaml'),
      mode    => '0644',
      group   => 'root',
      owner   => 'root',
    }
    file { '/opt/naemon_monitor/loki':
      ensure => directory,
      owner  => '10001',
      mode   => '0644',
      group  => '10001',
    }
    file { '/opt/naemon_monitor/mimir':
      ensure => directory,
      owner  => 'root',
      mode   => '0644',
      group  => 'root',
    }
    file { '/opt/naemon_monitor/mimir-server.yaml':
      ensure  => file,
      content => template('sunet/naemon_monitor/mimir-server.yaml'),
      mode    => '0644',
      group   => 'root',
      owner   => 'root',
    }
    file { '/opt/naemon_monitor/tempo':
      ensure => directory,
      owner  => '10001',
      mode   => '0644',
      group  => '10001',
    }
    file { '/opt/naemon_monitor/tempo-server.yaml':
      ensure  => file,
      content => template('sunet/naemon_monitor/tempo-server.yaml'),
      mode    => '0644',
      group   => 'root',
      owner   => 'root',
    }
    file { '/opt/naemon_monitor/alloy-server.alloy':
      ensure  => file,
      content => template('sunet/naemon_monitor/alloy-server.alloy'),
      mode    => '0644',
      group   => 'root',
      owner   => 'root',
    }
  }
  file { '/opt/naemon_monitor/grafana':
    ensure => directory,
    owner  => 'www-data',
    mode   => '0664',
    group  => 'root',
  }

  file { '/usr/lib/nagios/plugins/cosmos':
    ensure  => directory,
    recurse => true,
    mode    => '0644',
    group   => 'root',
    owner   => 'root',
  }

  $nagioscfg_dirs = ['/etc/', '/etc/naemon/', '/etc/naemon/conf.d/', '/etc/naemon/conf.d/nagioscfg/', '/etc/naemon/conf.d/cosmos/']
  $nagioscfg_dirs.each |$dir| {
    ensure_resource('file',$dir, {
        ensure => directory,
        mode   => '0644',
        group  => 'root',
        owner  => 'root',
    })
  }

  if $nsca {
    $nsca_encryption_method = lookup('nsca_encryption_method', Integer, undef, 14)
    $nsca_password = lookup('nsca_password', String, undef, 'NOT_SET_IN_HIERA')
    # Default to nagios.nordu.net (109.105.111.111)
    $nsca_server = lookup('nsca_server', String, undef, '109.105.111.111')
    ensure_resource('file','/etc/naemon/conf.d/nsca/', {
        ensure => directory,
        mode   => '0644',
        group  => 'root',
        owner  => 'root',
    })
    file { '/etc/naemon/conf.d/nsca/nsca_commands.cfg':
      ensure  => file,
      content => template('sunet/naemon_monitor/nsca_commands.cfg.erb'),
      mode    => '0644',
      group   => 'root',
      owner   => 'root',
    }
    file { '/opt/naemon_monitor/send_nsca.cfg':
      ensure  => file,
      content => template('sunet/naemon_monitor/send_nsca.cfg.erb'),
      mode    => '0644',
      group   => 'root',
      owner   => 'root',
    }
    file { '/opt/naemon_monitor/obsessive-commands.cfg':
      ensure  => file,
      content => file('sunet/naemon_monitor/obsessive-commands.cfg'),
        mode  => '0644',
        group => 'root',
        owner => 'root',
    }
  }

  sunet::nagioscfg::contactgroup { 'alerts': }

  unless 'load' in $optout_checks {
    sunet::nagioscfg::service { 'check_load':
      use            => 'naemon-service',
      hostgroup_name => [$nrpe_group],
      check_command  => 'check_nrpe!check_load',
      description    => 'System Load',
      require        => File['/etc/naemon/conf.d/nagioscfg/'],
    }
  }
  unless 'users' in $optout_checks {
    sunet::nagioscfg::service { 'check_users':
      use            => 'naemon-service',
      hostgroup_name => [$nrpe_group],
      check_command  => 'check_nrpe!check_users',
      description    => 'Active Users',
      require        => File['/etc/naemon/conf.d/nagioscfg/'],
    }
  }
  unless 'zombie_procs' in $optout_checks {
    sunet::nagioscfg::service { 'check_zombie_procs':
      use            => 'naemon-service',
      hostgroup_name => [$nrpe_group],
      check_command  => 'check_nrpe!check_zombie_procs',
      description    => 'Zombie Processes',
      require        => File['/etc/naemon/conf.d/nagioscfg/'],
    }
  }
  unless 'total_procs' in $optout_checks {
    sunet::nagioscfg::service { 'check_total_procs':
      use            => 'naemon-service',
      hostgroup_name => [$nrpe_group],
      check_command  => 'check_nrpe!check_total_procs_lax',
      description    => 'Total Processes',
      require        => File['/etc/naemon/conf.d/nagioscfg/'],
    }
  }
  unless 'dynamic_disk' in $optout_checks {
    sunet::nagioscfg::service { 'check_dynamic_disk':
      use            => 'naemon-service',
      hostgroup_name => [$nrpe_group],
      check_command  => 'check_nrpe!check_dynamic_disk',
      description    => 'Disk',
      require        => File['/etc/naemon/conf.d/nagioscfg/'],
    }
  }
  unless 'uptime' in $optout_checks {
    sunet::nagioscfg::service { 'check_uptime':
      use            => 'naemon-service',
      hostgroup_name => [$nrpe_group],
      check_command  => 'check_nrpe!check_uptime',
      description    => 'Uptime',
      require        => File['/etc/naemon/conf.d/nagioscfg/'],
    }
  }
  unless 'reboot' in $optout_checks {
    sunet::nagioscfg::service { 'check_reboot':
      use            => 'naemon-service',
      hostgroup_name => [$nrpe_group],
      check_command  => 'check_nrpe!check_reboot',
      description    => 'Reboot Needed',
      contact_groups => ['alerts'],
      require        => File['/etc/naemon/conf.d/nagioscfg/'],
    }
  }
  unless 'memory' in $optout_checks {
    sunet::nagioscfg::service { 'check_memory':
      use            => 'naemon-service',
      hostgroup_name => [$nrpe_group],
      check_command  => 'check_nrpe!check_memory',
      description    => 'System Memory',
      require        => File['/etc/naemon/conf.d/nagioscfg/'],
    }
  }
  unless 'entropy' in $optout_checks {
    sunet::nagioscfg::service { 'check_entropy':
      use            => 'naemon-service',
      hostgroup_name => [$nrpe_group],
      check_command  => 'check_nrpe!check_entropy',
      description    => 'System Entropy',
      require        => File['/etc/naemon/conf.d/nagioscfg/'],
    }
  }
  unless 'ntp_time' in $optout_checks {
    sunet::nagioscfg::service { 'check_ntp_time':
      use            => 'naemon-service',
      hostgroup_name => [$nrpe_group],
      check_command  => 'check_nrpe!check_ntp_time',
      description    => 'System NTP Time',
      require        => File['/etc/naemon/conf.d/nagioscfg/'],
    }
  }
  unless 'scriptherder' in $optout_checks {
    sunet::nagioscfg::service { 'check_scriptherder':
      use            => 'naemon-service',
      hostgroup_name => [$nrpe_group],
      check_command  => 'check_nrpe!check_scriptherder',
      description    => 'Scriptherder Status',
      contact_groups => ['naemon-admins'],
      require        => File['/etc/naemon/conf.d/nagioscfg/'],
    }
  }
  unless 'apt' in $optout_checks {
    sunet::nagioscfg::service { 'check_apt':
      use            => 'naemon-service',
      hostgroup_name => [$nrpe_group],
      check_command  => 'check_nrpe!check_apt',
      description    => 'Packages available for upgrade',
      require        => File['/etc/naemon/conf.d/nagioscfg/'],
    }
  }

  require sunet::nagios::nrpe_check_cosmos_keys
  sunet::nagioscfg::service {'check_cosmos_keys':
    use            => 'naemon-service',
    hostgroup_name => ['sunet::naemon_monitor'],
    check_command  => 'check_nrpe!check_cosmos_keys',
    description    => 'Cosmos GPG keys',
  }

  file { '/etc/naemon/conf.d/cosmos/naemon-hostgroups.cfg':
    ensure  => file,
    mode    => '0644',
    group   => 'root',
    owner   => 'root',

    content => template('sunet/naemon_monitor/naemon-hostgroups.cfg.erb'),
    require => File['/etc/naemon/conf.d/cosmos/'],
  }
  file { '/etc/naemon/conf.d/cosmos/naemon-host.cfg':
    ensure  => file,
    mode    => '0644',
    group   => 'root',
    owner   => 'root',
    content => template('sunet/naemon_monitor/naemon-host.cfg.erb'),
    require => File['/etc/naemon/conf.d/cosmos/'],
  }

  file { '/etc/naemon/conf.d/cosmos/naemon-service.cfg':
    ensure  => file,
    mode    => '0644',
    group   => 'root',
    owner   => 'root',
    content => template('sunet/naemon_monitor/naemon-service.cfg.erb'),
    require => File['/etc/naemon/conf.d/cosmos/'],
  }

  file { '/etc/naemon/conf.d/cosmos/naemon-contactgroups.cfg':
    ensure  => file,
    mode    => '0644',
    group   => 'root',
    owner   => 'root',
    content => template('sunet/naemon_monitor/naemon-contactgroups.cfg.erb'),
    require => File['/etc/naemon/conf.d/cosmos/'],
  }

  sunet::scriptherder::cronjob { 'thrukmaintenance':
    cmd           => '/usr/bin/docker exec --user www-data naemon_monitor-thruk-1 /usr/bin/thruk maintenance',
    minute        => '50',
    ok_criteria   => ['exit_status=0'],
    warn_criteria => ['exit_status=1', 'max_age=24h'],
  }

  if $naemon_automatic_repo_hosts {
    class { 'sunet::nagioscfg':
      additional_entities => $additional_entities,
      config              => 'naemon_monitor',
      default_host_group  => $default_host_group,
      manage_package      => false,
      manage_service      => false,
      cfgdir              => '/etc/naemon/conf.d/nagioscfg',
      host_template       => 'naemon-host',
      service             => 'sunet-naemon_monitor',
      single_ip           => true,
      require             => File['/etc/naemon/conf.d/nagioscfg/'],
      exclude_hosts       => $exclude_hosts,
      regexp_based_groups => $regexp_based_groups,
    }
  }
  else {
    class { 'sunet::nagioscfg':
      additional_entities => $additional_entities,
      config              => 'naemon_monitor',
      default_host_group  => $default_host_group,
      manage_package      => false,
      manage_service      => false,
      cfgdir              => '/etc/naemon/conf.d/nagioscfg',
      host_template       => 'naemon-host',
      hostgroups          => [],
      service             => 'sunet-naemon_monitor',
      single_ip           => true,
      require             => File['/etc/naemon/conf.d/nagioscfg/'],
      exclude_hosts       => $exclude_hosts,
    }
  }
}
