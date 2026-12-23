# Create command
define sunet::nagioscfg::command($command_line = undef) {
  concat::fragment {"${sunet::nagioscfg::config}_command_${name}":
    target  => "${sunet::nagioscfg::cfgdir}/${sunet::nagioscfg::config}_commands.cfg",
    content => template('sunet/nagioscfg/command.erb'),
    order   => '30',
  }
}
