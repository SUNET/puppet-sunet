# podman
class sunet::packages::podman (
    String[1] $package_name = 'podman',
    String[1] $package_version = 'installed',
    Array[String] $install_options = [],
) {
    package { 'podman':
        ensure          => $package_version,
        name            => $package_name,
        install_options => $install_options,
    }
}
