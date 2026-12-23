# Create contacts groups
define sunet::nagioscfg::contactgroup($cgalias = undef, $ensure = 'present', $members = undef) {
  $contactgroup_alias = $cgalias ? {
    undef   => $name,
    default => $cgalias
  }
  $def_members = $name in $sunet::nagioscfg::contactgroups ? {
    true  => $sunet::nagioscfg::contactgroups[$name],
    false => undef,
  }
  $contactgroup_members = $members ? {
    undef   => $def_members,
    default => join($members, ',')
  }
  concat::fragment {"${sunet::nagioscfg::config}_contactgroup_${name}":
    target  => "${sunet::nagioscfg::cfgdir}/${sunet::nagioscfg::config}_contactgroups.cfg",
    content => template('sunet/nagioscfg/contactgroup.erb'),
    order   => '30',
  }
}
