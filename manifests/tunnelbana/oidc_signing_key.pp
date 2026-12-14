# ID token signing key for one `oidc` frontend of sunet::tunnelbana.
#
# The file is `${keys_dir}/frontend-${slug}.key`, an unencrypted PKCS#8 EC
# P-256 key (use `signing_algorithm = "ES256"` or omit it, so it is inferred).
# The key is taken from the Hiera key `tunnelbana_frontend_${slug}_key` if set,
# otherwise one is generated once and then left alone. The public key is
# published through the frontend's JWKS endpoint, so regenerating it is safe
# for clients that refetch JWKS, but it invalidates already issued ID tokens.
define sunet::tunnelbana::oidc_signing_key(
  String $slug,
  String $keys_dir,
  Any    $service_to_notify = undef,
) {
  $key_file   = "${keys_dir}/frontend-${slug}.key"
  $hiera_name = "tunnelbana_frontend_${slug}_key"

  if lookup($hiera_name, undef, undef, undef) != undef {
    sunet::snippets::secret_file { $key_file:
      hiera_key => $hiera_name,
      owner     => '10001',
      group     => '10001',
      mode      => '0400',
      notify    => $service_to_notify,
    }
  } else {
    exec { "tunnelbana_frontend_${slug}_oidc_key":
      command => "openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ${key_file}",
      path    => ['/usr/bin', '/bin'],
      umask   => '0077',
      creates => $key_file,
    }

    # The key is generated as root; the container user must be able to read it.
    file { $key_file:
      owner   => '10001',
      group   => '10001',
      mode    => '0400',
      require => Exec["tunnelbana_frontend_${slug}_oidc_key"],
      notify  => $service_to_notify,
    }
  }
}
