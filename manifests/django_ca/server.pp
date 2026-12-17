# This puppet manifest is used to configure the sunet implementation of django-ca

# @param django_ca_servicename              The service name (fqdn) of the django-ca instance
# @param hsm_partition                      The name of the HSM partition where the django-ca root keys reside
# @param hsm_servers                        List of HSM servers used by the CA
# @param django_ca_db_servicename           The service name (fqdn) of the database used by django-ca
# @param django_ca_admin_gui                Enable or disable the django-ca admin web-gui
# @param django_ca_bg_task_runner           If running multiple app servers, only one should run background tasks
# @param django_ca_cmc                      Enable the CMS feature
# @param docker_pull_policy                 Lets you configure how you want the pull policy to work
# @param config_dir                         The local directory on the server where all config is stored
# @param django_ca_tag                      The version of djanog-ca to run
# @param django_ca_image                    The location of the docker image for django-ca
# @param nginx_tag                          The version of nginx to run
# @param server_fqdn                        The fqdn of the server, used in nginx.conf
# @param django_ca_log_level                Configure the log-level for django-ca: DEBUG, INFO, WARNING, ERROR, CRITICAL
class sunet::django_ca::server (
  String                    $django_ca_servicename,
  String                    $hsm_partition,
  Array                     $hsm_servers,
  String                    $django_ca_db_servicename,
  Boolean                   $django_ca_admin_gui = false,
  Boolean                   $django_ca_bg_task_runner = false,
  Boolean                   $django_ca_cmc = false,
  String                    $docker_pull_policy = 'daily',
  String                    $config_dir = '/opt/django-ca',
  String                    $django_ca_tag = 'latest',
  String                    $django_ca_image = 'platform.sunet.se/platform/django-ca',
  String                    $nginx_tag = '1.31-bookworm',
  String                    $server_fqdn = $facts['networking']['fqdn'],
  String                    $django_ca_db_user = 'djangoca',
  String                    $django_ca_db_name = 'djangoca',
  String                    $django_ca_log_level = 'INFO',
  Boolean                   $legacy_ca = false,
  Optional[String]          $default_ca_serial = undef,
) {

  $allowed_https_hosts = lookup('djangoca_allowed_https_hosts', Array, undef, [])
  sunet::nftables::allow { 'djangoca_allowed_https_hosts':
    from => $allowed_https_hosts,
    port => 443,
  }

  if ! $legacy_ca {
    file { '/etc/letsencrypt/renewal-hooks/deploy/djangoca':
      ensure  => file,
      mode    => '0700',
      content => file('sunet/django-ca/certbot-renewal-hook.sh'),
    }
  }

  # Get the HSM pin from hiera
  $pkcs11_pin = safe_hiera('pkcs11_pin')
  # Get the django-ca database password
  $djangoca_db_password = safe_hiera('djangoca_db_password')
  # Get the django-ca secret key
  $django_ca_secret_key = safe_hiera('django_ca_secret_key')

  # Create django-ca config file
  file { "${config_dir}/django-ca.yaml":
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => template('sunet/django-ca/django-ca.yaml.erb'),
  }

  # Create nginx config file
  file { "${config_dir}/nginx.conf":
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => template('sunet/django-ca/nginx.conf.erb'),
  }

  # Branding
  file { "${config_dir}/index.html":
    ensure  => file,
    content => file('sunet/django-ca/index.html'),
  }
  file { "${config_dir}/index.png":
    ensure  => file,
    content => file('sunet/django-ca/index.png'),
  }

  sunet::hsm::client_trust { 'hsms':
      hsm_servers => $hsm_servers,
      mode        => '0755',
  }
  sunet::hsm::client_auth {'client_cert':
      mode => '0755',
  }

  sunet::hsm::client_chrystoki {'/etc/Chrystoki.conf':
      hsm_servers => $hsm_servers,
  }

  # Wrapper to easier access django-ca
  file { '/usr/local/bin/django-ca':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0755',
    content => file('sunet/django-ca/django-ca'),
  }

  # Run django-ca
  sunet::docker_compose { 'django-ca':
    content          => template('sunet/django-ca/docker-compose.yml.erb'),
    service_name     => 'django-ca',
    compose_dir      => '/opt/',
    compose_filename => 'docker-compose.yml',
    description      => 'django-ca',
    mode             => '0755'
  }

  # Run django-ca background tasks (since we do not use celery beat:
  # https://django-ca.readthedocs.io/en/latest/quickstart/as_app.html#setup-regular-tasks)
  if $django_ca_bg_task_runner {
    sunet::scriptherder::cronjob { 'django-ca-generate_ocsp_keys':
      cmd         => '/usr/local/bin/django-ca generate_ocsp_keys',
      minute      => '20',
      ok_criteria => ['exit_status=0', 'max_age=3h'],
    }
    sunet::scriptherder::cronjob { 'django-ca-generate_crls':
      cmd         => '/usr/local/bin/django-ca generate_crls',
      minute      => '25',
      ok_criteria => ['exit_status=0', 'max_age=3h'],
    }
    sunet::scriptherder::cronjob { 'django-ca-acme_cleanup':
      # XXX future version of django-ca will probably contain preconfigured argument which can replace this shell execution
      cmd         => '/usr/local/bin/django-ca shell -c "import django_ca.tasks; django_ca.tasks.acme_cleanup"',
      minute      => '*/5',
      ok_criteria => ['exit_status=0', 'max_age=3h'],
    }
  }

  ## Monitoring
  # nrpe commands file
  file { '/etc/nagios/nrpe.d/nrpe-djangoca.cfg':
    ensure  => 'file',
    mode    => '0644',
    owner   => 'root',
    content => file('sunet/django-ca/nrpe-djangoca.cfg')
  }
  # sudo exceptions
  file { '/etc/sudoers.d/sudoers-djangoca':
    ensure  => 'file',
    mode    => '0440',
    owner   => 'root',
    content => file('sunet/django-ca/sudoers-djangoca')
  }
  # Custom monitoring scripts
  file { '/usr/local/sbin/check-djangoca-status':
    ensure  => 'file',
    mode    => '0755',
    owner   => 'root',
    content => file('sunet/django-ca/check-djangoca-status.py')
  }

}
