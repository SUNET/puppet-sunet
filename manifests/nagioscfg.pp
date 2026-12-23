# Nagios configuration class
class sunet::nagioscfg(
  $cfgdir              = '/etc/nagios3/conf.d',
  $config              = 'nagioscfg',
  $contactgroups       = {},
  $exclude_hosts       = [],
  $host_template       = 'generic-host',
  $hostgroups          = $facts['configured_hosts_in_cosmos'],
  $manage_package      = true,
  $manage_service      = true,
  $service             = 'nagios3',
  $single_ip           = false,
  $sort_alphabetically = false,
  Optional[String] $default_host_group = undef,
  Optional[Hash] $custom_host_fields = undef,
  Hash $additional_entities = {},
  Optional[String] $all_group = 'all',
  Hash $regexp_based_groups = {},

)
{
  exec { "${name}_reload_naemon":
    command     => '/usr/bin/systemctl reload sunet-naemon_monitor',
    onlyif      => '/usr/bin/systemctl is-active --quiet sunet-naemon_monitor',
    refreshonly => true,
  }

  if $manage_package {
    ensure_resource('package','nagios3', { ensure => present })
    ensure_resource('package','nagios-nrpe-plugin', { ensure => present })
  }
  if $manage_service {
    ensure_resource('service',$service, { ensure => running })
  }

  if $service == 'sunet-naemon_monitor' {
    $notify = Exec["${name}_reload_naemon"]
  } else {
    $notify = Service[$service]
  }

  file { '/etc/nagios-plugins/config/check_ssh_4_hostname.cfg':
    ensure  => file,
    content => template('sunet/nagioscfg/check_ssh_4_hostname.cfg.erb')
  }
  file { '/usr/bin/nagios-export.py':
    ensure  => file,
    content => template('sunet/nagioscfg/nagios-export.erb'),
    owner   => 'root',
    group   => 'root',
    mode    => '0755'
  }
  concat {"${cfgdir}/${config}_hostgroups.cfg":
    owner  => root,
    group  => root,
    mode   => '0644',
    notify => $notify,
  }
  concat::fragment {"${config}_hostgroups_header":
    target  => "${cfgdir}/${config}_hostgroups.cfg",
    content => '# Do not edit by hand - maintained by puppet',
    order   => '10',
  }
  concat {"${cfgdir}/${config}_hosts.cfg":
    owner  => root,
    group  => root,
    mode   => '0644',
    notify => $notify,
  }
  concat::fragment {"${config}_hosts_header":
    target  => "${cfgdir}/${config}_hosts.cfg",
    content => '# Do not edit by hand - maintained by puppet',
    order   => '10',
  }
  concat {"${cfgdir}/${config}_servicegroups.cfg":
    owner  => root,
    group  => root,
    mode   => '0644',
    notify => $notify,
  }
  concat::fragment {"${config}_servicegroups_header":
    target  => "${cfgdir}/${config}_servicegroups.cfg",
    content => '# Do not edit by hand - maintained by puppet',
    order   => '10',
  }
  concat {"${cfgdir}/${config}_services.cfg":
    owner  => root,
    group  => root,
    mode   => '0644',
    notify => $notify,
  }
  concat::fragment {"${config}_services_header":
    target  => "${cfgdir}/${config}_services.cfg",
    content => '# Do not edit by hand - maintained by puppet',
    order   => '10',
  }
  concat {"${cfgdir}/${config}_contactgroups.cfg":
    owner  => root,
    group  => root,
    mode   => '0644',
    notify => $notify,
  }
  concat::fragment {"${config}_contactgroups_header":
    target  => "${cfgdir}/${config}_contactgroups.cfg",
    content => '# Do not edit by hand - maintained by puppet',
    order   => '10',
  }
  concat {"${cfgdir}/${config}_commands.cfg":
    owner  => root,
    group  => root,
    mode   => '0644',
    notify => $notify,
  }
  concat::fragment {"${config}_commands_header":
    target  => "${cfgdir}/${config}_commands.cfg",
    content => '# Do not edit by hand - maintained by puppet',
    order   => '10',
  }
  concat {"${cfgdir}/${config}_contacts.cfg":
    owner  => root,
    group  => root,
    mode   => '0644',
    notify => $notify,
  }
  concat::fragment {"${config}_contacts_header":
    target  => "${cfgdir}/${config}_contacts.cfg",
    content => '# Do not edit by hand - maintained by puppet',
    order   => '10',
  }

  if $all_group in $hostgroups {
    each($hostgroups[$all_group]) |$hostname| {
      unless $hostname in $exclude_hosts {
        notify {"generating ${hostname}": }
        if $custom_host_fields == undef {
          sunet::nagioscfg::host { $hostname:
            single_ip           => $single_ip,
            sort_alphabetically => $sort_alphabetically,
            default_host_group  => $default_host_group
          }
        } elsif $custom_host_fields != undef {
          sunet::nagioscfg::host { $hostname:
            single_ip           => $single_ip,
            sort_alphabetically => $sort_alphabetically,
            default_host_group  => $default_host_group,
            custom_host_fields  => $custom_host_fields[$hostname]
          }
        }
      }
    }
  }

  each($hostgroups) |$hgn, $members| {
    if !($hgn in [$all_group, 'all']) {
      $filtered_members = delete($members, $exclude_hosts)
      sunet::nagioscfg::hostgroup {$hgn: members => $filtered_members}
    }
  }

  each($regexp_based_groups) |$name, $pattern| {
    $prefixed_name = "regexp__${name}"
    if !($prefixed_name in [$all_group, 'all']) {
      $all = delete($facts['configured_hosts_in_cosmos']['all'], $exclude_hosts)
      $r = Regexp($pattern)
      $regexped = filter($all) | $host | { $host =~ $r }
      sunet::nagioscfg::hostgroup {$prefixed_name: members => $regexped}
      $neg_matching = filter($all) | $host | { $host !~ $r }
      sunet::nagioscfg::hostgroup {"${prefixed_name}__neg": members => $neg_matching}

    }
  }

  # Run over all additional entities and create them but don't add any
  # default_host_group since the default group is uses add nrpe checks by
  # sunet::naemon_monitor and it's not sure if all additional hosts can talk
  # NRPE with us.
  each($additional_entities) |$hgn, $members| {
    each($members) |$hostname| {
      notify {"generating ${hostname}": }
      sunet::nagioscfg::host {$hostname: single_ip => $single_ip, sort_alphabetically => $sort_alphabetically}
    }
    sunet::nagioscfg::hostgroup {$hgn: members => $members}
  }

}
