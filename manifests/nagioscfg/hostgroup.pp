# Create host groups
define sunet::nagioscfg::hostgroup(
  $hgalias = undef,
  $members = undef,
  Optional[String] $notes_url = undef
) {
  $hostgroup_alias = $hgalias ? {
    undef   => $name,
    default => $hgalias
  }
  $def_members = $name in $sunet::nagioscfg::hostgroups ? {
    true  => $sunet::nagioscfg::hostgroups[$name],
    false => undef,
  }
  $hostgroup_members = $members ? {
    undef   => $def_members,
    default => join($members, ',')
  }
  concat::fragment {"${sunet::nagioscfg::config}_hostgroup_${name}":
    target  => "${sunet::nagioscfg::cfgdir}/${sunet::nagioscfg::config}_hostgroups.cfg",
    content => template('sunet/nagioscfg/hostgroup.erb'),
    order   => '30',
  }
}
