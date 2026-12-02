require "kamal"

module Manifold
  # Kamal requires login information to an image repo to do just about anything,
  # but that doesn't work well for a publicly-distributed deployment tool.
  #
  # These patches, built against Kamal 2.12.0, bypass registry validations for
  # username/password, as well as architecture, when pulling prebuilt images from GHCR.
  #
  # Kamal is pinned to 2.12.0 to avoid changes to these private methods.
  #
  # TODO: Fork Kamal into a gem that does all this for us without the wrapper.
  # TODO: Make these options in config, rather than default behaviors.
  module KamalPatches
    # When using --skip-push, Kamal typically requires the version be inlined in the command.
    # Instead, this change allows us to simply use the version defined in config.
    module ImageVersion
      def image
        super&.split(":", 2)&.first
      end

      def version
        @declared_version.presence || ENV["VERSION"] ||
          raw_config.image.to_s.split(":", 2)[1].presence || git_version
      end
    end

    # Require registry username/password only when a value is actually present,
    # otherwise skip it so we can pull public images without logging in.
    module RegistryValidator
      def validate_string_or_one_item_array!(key)
        return if config[key].nil?

        super
      end
    end

    # Skip `docker login` when no password is configured
    module RegistryLogin
      def login(registry_config: nil)
        registry_config ||= config.registry
        return if registry_config.password.nil?

        super
      end
    end

    # Skip Kamal validations for builder arch when we're pulling prebuilt images.
    module BuilderValidator
      def validate!
        config["arch"] = "amd64" if config.is_a?(Hash) && config["arch"].blank?

        super
      end
    end
  end
end

Kamal::Configuration.prepend(Manifold::KamalPatches::ImageVersion)
Kamal::Configuration::Validator::Registry.prepend(Manifold::KamalPatches::RegistryValidator)
Kamal::Commands::Registry.prepend(Manifold::KamalPatches::RegistryLogin)
Kamal::Configuration::Validator::Builder.prepend(Manifold::KamalPatches::BuilderValidator)
