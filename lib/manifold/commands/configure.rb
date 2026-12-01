# frozen_string_literal: true

require "securerandom"
require_relative "../config"
require_relative "../banner"

module Manifold
  module Commands
    class Configure < Manifold::Command
      desc "Interactive wizard to generate a deployment configuration"

      IPV4_REGEX = /\A(\d{1,3}\.){3}\d{1,3}\z/
      MANIFOLD_REPO = "https://github.com/ManifoldScholar/manifold.git"

      def call(**options)
        print_intro
        initialize_config(options[:destination])
        if options[:regenerate]
          ensure_regeneratable!
        else
          announce_config_state
          prompt_server
          prompt_image
          prompt_database
          prompt_storage
          resolve_secrets
        end
        @config.write
        print_summary
      end

      private

      def print_intro
        Manifold::Banner.print
        UI.newline
        UI.info "This application will help you set up a Manifold deployment configuration."
        UI.info "Once we're done, and your server is ready, you should be able to deploy a Manifold installation easily."
        UI.newline
        UI.info "I'm going to ask you a number of questions about your hosting infrastructure and how you want Manifold"
        UI.info "to work. Default values are in parentheses, just press the Enter key to accept the default."
      end

      def initialize_config(dest_opt)
        UI.step "First, choose a unique destination name for this deployment."

        UI.info "I'd recommend something that describes the environment, like 'production' or 'staging'."
        UI.info "If you select an existing destination, I'll load it so you can modify it. Otherwise, we'll start from scratch."
        UI.newline
        dest = dest_opt || prompt.ask("Destination name:", default: "production", required: true)
        UI.newline

        @config = Config.load(dest)
      end

      def announce_config_state
        if @config.persisted?
          UI.warn "Editing existing config for '#{@config.dest}'. Current values are set as defaults."
          UI.newline
          UI.warn "NOTE: When you finish this wizard, the existing #{@config.dest} configuration will be overwritten!"
        else
          UI.warn "No existing config for '#{@config.dest}' found. Starting fresh."
        end
      end

      def ensure_regeneratable!
        return if @config.persisted? && @config.secrets_loaded?

        UI.newline
        UI.error "Cannot regenerate '#{@config.dest}': no saved settings found."
        UI.info "  Run 'bin/deploy configure -d #{@config.dest}' first to create them."
        exit 1
      end

      # -- Prompt methods -----------------------------------------------------

      def prompt_server
        UI.step "Tell me about the server on which you'll be hosting Manifold."

        UI.info "The server must be accessible from this machine."
        ask_setting :server_ip, "Server IPv4 address:", required: true, newline: :after do |q|
          q.validate(IPV4_REGEX, "Invalid IPv4 address; it should look something like 123.45.67.890")
        end

        UI.info "Manifold will attempt to get a SSL certificate for this domain. Make sure its DNS points to the IP address you entered above."
        ask_setting :domain, "Domain name: (none, IP only, no SSL):", default: ""
      end

      def prompt_image
        UI.step "How do you want to build Manifold?"

        UI.info "Most installations benefit from using the official prebuilt images."
        UI.info "Only select 'build' if you have advanced needs and capability (such as running a customized build)."

        select_setting :image_source, "Image source:", %w[prebuilt build], default: "prebuilt", newline: :after

        if @config.local_build?
          UI.info "Manifold images will be built from a git subrepository when you deploy."
          if prompt.yes? "You must have Manifold checked out as a submodule at /manifold. Do you want me to do this for you?"
            UI.warn "Pulling Manifold into a submodule. Please wait..."
            submodule_result = system("git", "-C", Config.root, "submodule", "update", "--init", "--remote", "--recursive", "--", "manifold")
            UI.newline
            if submodule_result
              UI.info "Done. By default, I pulled the latest stable release. You can change this in .gitmodules, if you want."
            else
              UI.error "Something went wrong. You may need to perform this action yourself:"
              UI.newline
              UI.warn "git submodule update --init --remote --recursive -- manifold"
            end
          end

          UI.newline

          UI.info "Native gems need to be compiled for the proper architecture based on your server."
          select_setting :arch, "Server architecture:", %w[amd64 arm64], default: "amd64"
        else
          UI.info "Entering a major version (i.e. 'v10') will pull the latest minor and patch version available at time of deployment (i.e. v10.X.Y)."
          UI.info "Entering a minor version (i.e. 'v10.0') will pull the latest patch version of the minor version provided (i.e. v10.0.X)."
          UI.info "Entering a patch version (i.e. 'v10.0.0') will pin to exactly that version (i.e. v10.0.0 only)."
          ask_setting :image_version, "Manifold version to deploy:", default: Config::DEFAULT_VERSION, required: true,
                      parser: ->(result) { result.delete_prefix("v").prepend("v") }
        end
      end

      def prompt_database
        UI.step "How is your database hosted?"
        UI.info "If you select 'local', we'll set up a database that'll run on your server."
        UI.info "If you have an existing database already that you want to use (such as a managed database), select 'external'."
        select_setting :database, "Database:", %w[local external], default: "local"

        if @config.local_database?
          prompt_postgres_version
          return
        end

        ask_setting :db_host, "Database host:", required: true
        ask_setting :db_port, "Database port:", default: "5432"
        ask_setting :db_user, "Database user:", default: "manifold"
        ask_setting :db_name, "Database name:", default: "manifold_production"
      end

      def prompt_postgres_version
        current = @config.postgres_version
        choices = Config::POSTGRES_VERSIONS.select { |v| v.to_i >= current.to_i }

        UI.newline
        if @config.persisted?
          UI.info "This deployment is currently using PostgreSQL version #{current}. You can upgrade to a newer major version, but you cannot downgrade."
          if choices.size > 1
            UI.warn "Upgrades run automatically on your next deploy."
            UI.warn "The database will be offline during the upgrade. Plan for downtime."
            UI.warn "Back up the database first!"
          end
        else
          UI.info "Choose a PostgreSQL major version. You can upgrade it later, but never downgrade."
        end

        select_setting :postgres_version, "PostgreSQL version:", choices, default: current
      end

      def prompt_storage
        UI.step "Where should Manifold store its files?"

        if @config.minio_storage?
          UI.warn "This configuration uses MinIO. You can continue to use MinIO, but is no longer supported for new deployments."
          UI.info "To move off MinIO, migrate its objects to SeaweedFS, external S3, or local storage, then re-run this wizard."
          return
        end

        UI.info "Manifold can store files on the local filesystem, in a self-hosted SeaweedFS accessory (S3-compatible),"
        UI.info "or in an external S3-compatible bucket (AWS, DigitalOcean Spaces, Cloudflare R2, etc.)."
        select_setting :storage, "Storage backend:", %w[local seaweedfs s3], default: "local"
        return unless @config.s3_storage?

        ask_setting :s3_endpoint, "S3 endpoint URL:", required: true
        ask_setting :s3_region,   "S3 region:", default: "us-east-1"
        ask_setting :s3_bucket,   "S3 bucket name:", required: true
        yes_setting :s3_force_path_style,
          "Use path-style URLs? (yes for most providers, no for AWS S3)",
          default: true
      end

      def resolve_secrets
        fill_secret :secret_key_base,      "SECRET_KEY_BASE",      generator: :hex
        fill_secret :postgres_password,    "POSTGRES_PASSWORD",    generator: :password if @config.local_database?
        fill_secret :db_password,          "Database password"                          if @config.external_database?
        fill_secret :minio_root_password,  "MINIO_ROOT_PASSWORD",  generator: :password if @config.minio_storage?
        fill_secret :s3_access_key_id,     "S3_ACCESS_KEY_ID",     generator: :password if @config.seaweedfs_storage?
        fill_secret :s3_secret_access_key, "S3_SECRET_ACCESS_KEY", generator: :password if @config.seaweedfs_storage?
        fill_secret :s3_access_key_id,     "S3 access key ID"                           if @config.s3_storage?
        fill_secret :s3_secret_access_key, "S3 secret access key"                       if @config.s3_storage?
      end

      def fill_secret(field, label, generator: nil)
        return unless blank?(@config.public_send(field))

        value = generator && auto_generate? ? generate(generator) : prompt.ask("#{label}:", required: true)
        @config.public_send("#{field}=", value)
      end

      def auto_generate?
        return @auto_generate if defined?(@auto_generate)
        return @auto_generate = @config.secrets_loaded? if @config.secrets_loaded?

        if @auto_generate.nil?
          UI.info "Manifold needs random, cryptographically secure secret keys. Would you like me to generate them for you?"
          @auto_generate = prompt.yes?("Auto-generate secrets where possible?")
        end
      end

      def generate(strategy)
        case strategy
        when :hex      then SecureRandom.hex(64)
        when :password then SecureRandom.alphanumeric(32)
        end
      end

      # -- Setting prompt helpers ---------------------------------------------
      #
      # Each helper reads the current value from @config, uses it as the
      # default for the prompt (or falls back to the supplied default: if blank),
      # then writes the chosen value back into @config.

      def ask_setting(key, message, default: nil, required: false, newline: :none, parser: nil, &block)
        current = @config.public_send(key)
        current = default if blank?(current)

        result = wrap_question(newline) do
          prompt.ask(message, default: current, required:) do |q|
            block&.call(q)
          end
        end

        if required && blank?(result)
          UI.error "A response for this question is required."
          return ask_setting(key, message, default:, required:, newline:, &block)
        end

        result = parser.call(result) if parser

        @config.public_send("#{key}=", result)
      end

      def select_setting(key, message, choices, default: nil, newline: :none)
        current = @config.public_send(key)
        current = default if blank?(current)

        options = {}
        index = choices.index(current)
        options[:default] = index + 1 if index

        result = wrap_question(newline) do
          prompt.select(message, choices, **options)
        end
        @config.public_send("#{key}=", result)
      end

      # yes? takes a boolean default, so we use nil? rather than blank?
      # (false is a valid value, not a missing value).
      def yes_setting(key, message, default: nil, newline: :none)
        current = @config.public_send(key)
        current = default if current.nil?
        result = wrap_question(newline) do
          prompt.yes?(message, default: current)
        end
        @config.public_send("#{key}=", result)
      end

      def wrap_question(newline, &block)
        UI.newline if %i[before both].include? newline

        result = yield

        UI.newline if %i[after both].include? newline

        result
      end

      # -- Output -------------------------------------------------------------

      def print_summary
        UI.happy "Configuration complete!"
        UI.newline
        UI.step "Files generated:"
        UI.info "  config/deploy.#{@config.dest}.yml"
        UI.info "  .kamal/secrets.#{@config.dest}"

        UI.newline

        UI.happy "Images"
        if @config.prebuilt?
          UI.info "Using prebuilt images from GHCR (manifold-api / manifold-client #{@config.image_version})"
        else
          UI.info "Building locally at deploy time from the manifold/ submodule (#{@config.arch})"
        end

        UI.newline

        UI.happy "Server"

        if @config.ssl_disabled?
          UI.warn "Note: No domain was set."
          UI.info "SSL is disabled and the server will be accessible at http://#{@config.server_ip}."
          UI.info "You can add a domain later by re-running this wizard and selecting the '#{@config.dest}' destination."
          UI.newline
        else
          UI.info "Will deploy to #{@config.server_ip} and available at #{@config.domain}."
        end

        UI.newline
        UI.happy "Database"

        if @config.external_database?
          UI.info "External (#{@config.db_host}:#{@config.db_port})"
          UI.info "Manifold will attempt to connect to this database."
          UI.info "No database container will be deployed to your server."
          UI.newline
          UI.warn "IMPORTANT: External databases are not created by the deployment."
          UI.warn "Create these on your cluster before running 'kamal deploy':"
          UI.info "  CREATE DATABASE #{@config.db_name};"
          UI.info "  CREATE DATABASE #{@config.db_name}_cache;"
        else
          UI.info "Local PostgreSQL #{@config.postgres_version} container"
          UI.info "The database will be created and initialized as part of the deployment."
        end

        UI.newline
        UI.happy "Storage"

        case @config.storage
        when "local"
          UI.info "Local filesystem (uploads persist in /srv/app/public/system)"
        when "minio"
          UI.info "Storage: MinIO (legacy S3-compatible accessory)"
          UI.info "The existing MinIO storage accessory will be deployed alongside the application."
        when "seaweedfs"
          UI.info "Storage: SeaweedFS (S3-compatible object storage)"
          UI.info "The storage accessory will be deployed alongside the application."
        when "s3"
          UI.info "Storage: external S3 (#{@config.s3_endpoint})"
          UI.info "No storage container will be deployed."
        end

        UI.newline

        UI.step "Next steps:"

        UI.info "Read the summary above closely, and prepare any external dependencies as described."
        UI.info "Then, you can deploy your Manifold installation with:"
        UI.info "  kamal setup -d #{@config.dest}"

        UI.newline

        UI.step "Enjoy your Manifold instance!"

        UI.happy "Visit us at https://manifoldapp.org"
        UI.happy "Or join the discussion at https://github.com/ManifoldScholar/manifold"

        UI.newline

        UI.info "Bye!"

        UI.newline
      end

      def blank?(value)
        value.nil? || value.to_s.empty?
      end
    end
  end
end
