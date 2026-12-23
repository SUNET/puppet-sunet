# Create service groups
define sunet::nagioscfg::servicegroup(
  $sgalias = undef,
  $members = undef,
  Optional[String] $notes_url = undef
) {
  $servicegroup_alias = $sgalias ? {
    undef   => $name,
    default => $sgalias
  }
  $servicegroup_members = $members ? {
    undef   => undef,
    default => join($members, ',')
  }
  concat::fragment {"${sunet::nagioscfg::config}_servicegroup_${name}":
    target  => "${sunet::nagioscfg::cfgdir}/${sunet::nagioscfg::config}_servicegroups.cfg",
    content => template('sunet/nagioscfg/servicegroup.erb'),
    order   => '30',
  }
}
