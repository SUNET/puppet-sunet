# Use a template to create a host config

# @param ip_override_map  If you for some reason can't rely on dns_lookup, you can use this parameter to provide a fqdn -> IP hash
define sunet::nagioscfg::host(
  $single_ip                           = false,
  $action_url                          = undef,
  $sort_alphabetically                 = false,
  Optional[String] $default_host_group = undef,
  Optional[String] $notes_url          = undef,
  Optional[Hash] $custom_host_fields = undef,
  Optional[Array] $ip_override = undef,
) {

  # Determine if a static IP list is provided, else fall back to dns_lookup like before
  if $ip_override {
    $unsorted_temp_ip_list = $ip_override
  } else {
    $unsorted_temp_ip_list = dns_lookup($name)
  }
  if $sort_alphabetically {
    $temp_ip_list = sort($unsorted_temp_ip_list)
  } else {
    $temp_ip_list = $unsorted_temp_ip_list
  }
  if $single_ip {
    $host_ip_list = [ $temp_ip_list[0] ]
  } else {
    $host_ip_list = $temp_ip_list
  }

  $host_ips = $host_ip_list ? {
    undef   => undef,
    []      => undef,
    default => join($host_ip_list, ',')
  }

  # BYOF (Bring Your Own Fact) for the parents. For insperation see swamid-ops
  # and the facters for the monitor hosts.
  if $facts["parents_to_${name}"]{
    $parents = $facts["parents_to_${name}"]
  }

  concat::fragment {"${sunet::nagioscfg::config}_host_${name}":
    target  => "${sunet::nagioscfg::cfgdir}/${sunet::nagioscfg::config}_hosts.cfg",
    content => template('sunet/nagioscfg/host.erb'),
    order   => '30',
  }
}
