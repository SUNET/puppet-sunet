# A trusted module supplies the unit fragment and versioned image policy.
define sunet::podman2::container (
  Pattern[/\A[a-z][a-z0-9_]*\/[a-z][a-z0-9_]*\/[a-z0-9_-]+\z/] $profile,
  String[1] $quadlet,
  Pattern[/\As0:c\d+,c\d+\z/] $level,
  Hash $bindings,
  Array[Pattern[/\A[a-z][a-z0-9-]*\z/]] $after_units = [],
) {
  include sunet::podman2
  if !$sunet::podman2::lockdown or $title !~ /\A[a-z][a-z0-9-]*\z/ {
    fail("Invalid lockdown container declaration: ${title}")
  }
  [$namespace, $image, $revision] = split($profile, '/')
  $base = "${namespace}/podman2/images/${image}/${revision}"
  $spec = parseyaml(file("${base}/profile.yaml"))
  $module = $spec['module']
  if $module !~ /\A[a-z][a-z0-9_]*\z/ or $spec['revision'] != $revision {
    fail("Invalid module name or revision in ${profile}")
  }
  # Fail on missing image requirements while compiling, before enrolling a host.
  $required_fields = {
    'domain'        => Pattern[/\A[a-z][a-z0-9_]*\z/],
    'tag'           => Pattern[/\A[a-z0-9.-]+(:[0-9]+)?\/[a-z0-9._\/-]+:[a-zA-Z0-9_.-]+\z/],
    'platform'      => Enum['linux/amd64'],
    'dependencies'  => Array[Pattern[/\A[a-z][a-z0-9_]*\z/]],
    'checks'        => Array[String[1], 1],
    'executables'   => Array[Hash, 1],
    'datasets'      => Hash[String[1], Hash],
    'unit_contract' => Hash[Enum['Exec', 'Entrypoint', 'User', 'HealthCmd'], String[1]],
    'startup'       => Struct[{
      'Entrypoint'    => Optional[Array[String]],
      'Cmd'           => Optional[Array[String]],
      'User'          => Optional[String],
      'WorkingDir'    => Optional[String],
      'config_sha256' => Pattern[/\A[0-9a-f]{64}\z/],
    }],
  }
  $required_fields.each |$key, $type| {
    assert_type($type, $spec[$key]) |$expected, $actual| {
      fail("Image profile ${profile}: ${key} requires ${expected}, got ${actual}")
    }
  }
  if sort(keys($bindings)) != sort(keys($spec['datasets'])) {
    fail("Image profile ${profile}: supply exactly the declared dataset bindings")
  }
  $cil = file("${base}/${module}.cil")
  if $cil !~ /\S/ {
    fail("Image profile ${profile}: SELinux policy must not be empty")
  }
  $record = {
    'name' => $title, 'profile' => $spec, 'source' => $profile,
    'cil' => $cil, 'quadlet' => $quadlet,
    'level' => $level, 'bindings' => $bindings, 'after' => $after_units,
  }
  concat::fragment { "podman2 container ${title}":
    target  => '/etc/sunet-podman2/catalog',
    content => inline_template('<%= @record.to_json %><%= "\n" %>'),
  }
}
