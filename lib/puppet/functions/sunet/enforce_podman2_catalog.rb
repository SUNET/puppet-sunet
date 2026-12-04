# frozen_string_literal: true

# Inspect the final catalog, including declarations evaluated after the host class.
Puppet::Functions.create_function(:'sunet::enforce_podman2_catalog', Puppet::Functions::InternalFunction) do
  dispatch :register_check do
    scope_param
  end

  def register_check(scope)
    validator = Class.new(Puppet::Parser::Compiler::CatalogValidator) do
      def validate
        invent = catalog.resource('Class', 'Sunet::Inventpod')
        if invent && invent[:public_https] && invent[:site_redirect_service]
          %w[nftables firewalld].each do |name|
            service = catalog.resource('Service', name)
            if service && (service[:ensure].to_s == 'running' || service[:enable].to_s == 'true')
              raise Puppet::Parser::Compiler::CatalogValidationError,
                    "The Invent site redirect conflicts with managed Service[#{name}]"
            end
          end
        end

        legacy_hosts = %w[sunet::dockerhost sunet::dockerhost2 sunet::podmanhost]
        legacy_types = %w[sunet::docker_run sunet::docker_compose sunet::docker_compose_service
                          sunet::podman_compose sunet::podman_compose_service docker::run docker::image]
        catalog.resources.each do |resource|
          if (resource.type.to_s.downcase == 'class' && legacy_hosts.include?(resource.title.downcase)) ||
             legacy_types.include?(resource.type.to_s.downcase)
            raise Puppet::Parser::Compiler::CatalogValidationError,
                  "Convert #{resource.ref} to sunet::podman2::container with a reviewed image profile before switching hosts"
          end
          next unless resource.type.to_s.downcase == 'file'
          next if resource[:ensure].to_s == 'absent'

          path = (resource[:path] || resource.title).to_s
          quadlet = path.match?(%r{/(?:\.config/containers/systemd|containers/systemd)(?:/|$)})
          direct_unit = quadlet && (path.match?(/\.(?:container|kube|pod)(?:$|\.d\/)/) || resource[:recurse])
          service = path.match?(%r{/(?:\.config/systemd/user|systemd/(?:user|system))/[^/]+\.service(?:$|\.d/)})
          manual = service && resource[:content].to_s.match?(/\b(?:podman|docker)(?:-compose)?\b/)
          if direct_unit || manual
            raise Puppet::Parser::Compiler::CatalogValidationError,
                  "Use sunet::podman2::container with an image profile for #{path} on this enrolled host"
          end
        end
      end
    end
    scope.compiler.add_catalog_validator(validator)
    nil
  end
end
