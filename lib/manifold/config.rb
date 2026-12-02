require "yaml"
require "erb"
require "fileutils"
require "securerandom"
require "active_support/core_ext/hash/keys"
require "active_support/core_ext/object/deep_dup"

module Manifold
  # In-memory truth of a destination's Kamal deploy config: the generated
  # config/deploy.<dest>.yml override and its .kamal/secrets.<dest> file.
  #
  # A Config parses an existing destination into internal state, exposes the
  # deployment options as readable/writable attributes, and serializes itself
  # back out. Each option owns a known set of Kamal keys; applying an option
  # reconciles those keys (and only those), so a value switched from s3 to
  # local removes the stale s3 keys while any key no option owns is preserved.
  #
  # The override deep-merges on top of the committed config/deploy.yml base, so
  # it carries only the per-destination deltas; anything shared lives in the
  # base.
  class Config
    BASE_CONFIG_PATH = "config/deploy.yml"

    GHCR_SERVER = "ghcr.io".freeze
    GHCR_API_IMAGE = "manifoldscholar/manifold-api".freeze
    GHCR_CLIENT_IMAGE = "ghcr.io/manifoldscholar/manifold-client".freeze
    LOCAL_API_IMAGE = "manifold-api".freeze
    LOCAL_CLIENT_IMAGE = "localhost:5555/manifold-client:latest".freeze
    LOCAL_REGISTRY = "localhost:5555".freeze
    DEFAULT_VERSION = "v10".freeze

    # The S3-compatible accessory store for new deployments. MinIO is the legacy
    # equivalent, kept running for destinations that already use it.
    SEAWEEDFS_IMAGE = "chrislusf/seaweedfs:4.56".freeze
    MINIO_IMAGE = "minio/minio:RELEASE.2022-09-25T15-44-53Z".freeze

    POSTGRES_IMAGE = "pgautoupgrade/pgautoupgrade".freeze
    POSTGRES_VERSIONS = %w[15 16 17 18 19].freeze
    DEFAULT_POSTGRES_VERSION = "17".freeze

    # Postgres 18 moved PGDATA into a versioned subdirectory and relocated the
    # image's declared volume from the data dir to its parent, so the mount
    # target differs on either side of that boundary.
    POSTGRES_DATA_DIR = "/var/lib/postgresql".freeze
    POSTGRES_DATA_DIR_LEGACY = "/var/lib/postgresql/data".freeze
    POSTGRES_VERSIONED_DATADIR_MIN = 18

    # Non-secret deployment options. Each is read from and written to the
    # generated override on parse/serialize.
    OPTIONS = %i[
      server_ip domain arch image_source image_version
      database db_host db_port db_user db_name
      storage s3_endpoint s3_region s3_bucket s3_force_path_style
    ].freeze

    # Secret values, held separately and serialized to the secrets file.
    SECRETS = %i[
      secret_key_base postgres_password db_password
      minio_root_password s3_access_key_id s3_secret_access_key
    ].freeze

    # Maps secrets-file keys to attribute names. Single source of truth for
    # which raw secret values round-trip back into memory on parse.
    SECRET_KEYS = {
      "SECRET_KEY_BASE" => :secret_key_base,
      "POSTGRES_PASSWORD" => :postgres_password,
      "RAILS_DB_PASS" => :db_password,
      "MINIO_ROOT_PASSWORD" => :minio_root_password,
      "S3_ACCESS_KEY_ID" => :s3_access_key_id,
      "S3_SECRET_ACCESS_KEY" => :s3_secret_access_key,
    }.freeze

    # env.clear keys owned by the core, database, and storage options. These
    # are cleared and re-emitted on serialize so a changed option never leaves
    # a stale key behind; keys outside these sets are left untouched.
    CORE_ENV_KEYS = %i[SSL_ENABLED DOMAIN CLIENT_BROWSER_API_URL].freeze
    DB_ENV_KEYS = %i[
      RAILS_DB_HOST RAILS_DB_PORT RAILS_DB_USER RAILS_DB_NAME
      RAILS_CACHE_DB_HOST RAILS_CACHE_DB_PORT RAILS_CACHE_DB_USER RAILS_CACHE_DB_NAME
      PGHOST PGPORT PGUSER
    ].freeze
    STORAGE_ENV_KEYS = %i[
      UPLOAD_CDN_HOST UPLOAD_USE_ASSET_CDN UPLOAD_MAPPED_HOST
      MANIFOLD_SETTINGS_STORAGE_PRIMARY MANIFOLD_SETTINGS_STORAGE_PRIMARY_PREFIX
      MANIFOLD_SETTINGS_STORAGE_CACHE_PREFIX MANIFOLD_SETTINGS_STORAGE_TUS_PREFIX
      S3_ENDPOINT S3_FORCE_PATH_STYLE S3_REGION UPLOAD_BUCKET
    ].freeze

    SECRET_LIST_S3 = %w[
      SECRET_KEY_BASE RAILS_SECRET_KEY RAILS_DB_PASS RAILS_CACHE_DB_PASS
      S3_ACCESS_KEY_ID S3_SECRET_ACCESS_KEY PGPASSWORD
    ].freeze

    class << self
      def root
        File.expand_path("../..", __dir__)
      end

      def deploy_file(dest)
        File.join(root, "config/deploy.#{dest}.yml")
      end

      def secrets_file(dest)
        File.join(root, ".kamal/secrets.#{dest}")
      end

      def exist?(dest)
        File.exist?(deploy_file(dest))
      end

      # @param path [String]
      # @return [Hash] parsed YAML (through ERB) with symbol keys
      def parse(path)
        YAML.safe_load(ERB.new(File.read(path)).result, aliases: true).deep_symbolize_keys
      end

      # @return [Hash] the committed base config, symbol-keyed
      def base_config
        parse(File.join(root, BASE_CONFIG_PATH))
      end

      # Always returns a Config for the destination, parsing files that exist.
      # Use #persisted? / #secrets_loaded? to ask what was actually loaded.
      # @param dest [String]
      # @return [Config]
      def load(dest)
        new(dest).tap(&:parse_files)
      end

      # @param dest [String]
      # @return [Config]
      # @raise [RuntimeError] if the destination config file does not exist
      def resolve_host(dest)
        raise "#{deploy_file(dest)} not found" unless exist?(dest)

        load(dest).host
      end
    end

    attr_accessor(*OPTIONS, *SECRETS)
    attr_writer :postgres_version
    attr_reader :dest

    # @param dest [String]
    def initialize(dest)
      @dest = dest
      @override = {}
    end

    # Populate internal state from the destination's files, if present.
    # @return [void]
    def parse_files
      if self.class.exist?(dest)
        @override = self.class.parse(self.class.deploy_file(dest))
        read_options
        @persisted = true
      end

      loaded = read_secret_values
      if loaded.any?
        loaded.each { |file_key, value| set_secret(file_key, value) }
        @secrets_loaded = true
      end
    end

    def persisted? = @persisted == true
    def secrets_loaded? = @secrets_loaded == true

    # True if the deploy file exists but could not be parsed into options.
    def stale? = !persisted? && self.class.exist?(dest)

    # --- predicates ---------------------------------------------------------

    def prebuilt? = image_source != "build"
    def local_build? = image_source == "build"
    def local_database? = database == "local"
    def external_database? = database == "external"
    def local_storage? = storage == "local"
    def seaweedfs_storage? = storage == "seaweedfs"
    # MinIO is legacy; support it for existing configs, but not allowed for new ones
    def minio_storage? = storage == "minio"
    def s3_storage? = storage == "s3"
    # A self-hosted S3 accessory container (SeaweedFS, or legacy MinIO).
    def accessory_storage? = seaweedfs_storage? || minio_storage?
    def s3_compatible? = accessory_storage? || s3_storage?
    def ssl_disabled? = domain.nil? || domain.to_s.empty?
    def postgres_versioned_datadir? = postgres_version.to_i >= POSTGRES_VERSIONED_DATADIR_MIN

    # --- derived values -----------------------------------------------------

    def svc = "manifold-#{dest}"
    def effective_domain = ssl_disabled? ? server_ip : domain
    def client_url = ssl_disabled? ? "http://#{server_ip}" : "https://#{domain}"

    def postgres_version = @postgres_version || DEFAULT_POSTGRES_VERSION
    def postgres_image = "#{POSTGRES_IMAGE}:#{postgres_version}-alpine"
    def postgres_data_mount = postgres_versioned_datadir? ? POSTGRES_DATA_DIR : POSTGRES_DATA_DIR_LEGACY

    # Preserved from an existing deploy file if present, so established
    # destinations keep their original volume; new ones get the namespaced name.
    def uploads_volume_name = @uploads_volume_name || "manifold-#{dest}-uploads"

    # [host, ssh_user, dest] — ssh_user comes from the committed base.
    # @return [Array(String, String, String)]
    def host
      ssh_user = self.class.base_config.dig(:ssh, :user) || "root"
      [server_ip, ssh_user, dest]
    end

    # Merged base + override accessories, used to enumerate a destination's
    # containers. String-keyed to match callers that build container names.
    # @return [Hash]
    def accessories
      base = self.class.base_config[:accessories] || {}
      base.merge(to_override[:accessories] || {}).deep_stringify_keys
    end

    # Raw secret values parsed from the secrets file (excludes $VAR refs).
    # @return [Hash{String => String}]
    def secrets
      read_secret_values
    end

    # --- serialization ------------------------------------------------------

    # @return [String] full deploy.<dest>.yml content: header + serialized override
    def to_yaml
      "#{header}\n#{to_override.deep_stringify_keys.to_yaml.sub(/\A---\n/, "")}"
    end

    # Write both the deploy override and the secrets file.
    # @return [void]
    def write
      FileUtils.mkdir_p(File.dirname(self.class.deploy_file(dest)))
      FileUtils.mkdir_p(File.dirname(self.class.secrets_file(dest)))
      File.write(self.class.deploy_file(dest), to_yaml)
      File.write(self.class.secrets_file(dest), secrets_content)
    end

    # The override hash: preserved unmanaged state with every managed section
    # reconciled from the current option values.
    # @return [Hash]
    def to_override
      h = @override.deep_dup
      reconcile_image(h)
      h[:servers] = servers
      h[:proxy] = { host: effective_domain }
      reconcile_env(h)
      reconcile_accessories(h)
      h
    end

    private

    # --- parsing ------------------------------------------------------------

    def read_options
      env = @override.dig(:env, :clear) || {}

      self.server_ip = @override.dig(:servers, :web, :hosts)&.first
      self.domain = env[:SSL_ENABLED] == "false" ? "" : @override.dig(:proxy, :host)
      self.arch = @override.dig(:builder, :arch) || "amd64"
      read_image_options
      read_database_options(env)
      read_storage_options(env)
    end

    def read_image_options
      if @override.key?(:builder)
        self.image_source = "build"
      else
        self.image_source = "prebuilt"
        self.image_version = @override[:image].to_s.split(":").last
      end
    end

    def read_database_options(env)
      if @override.dig(:accessories, :db)
        self.database = "local"
        @postgres_version = read_postgres_version
      else
        self.database = "external"
        self.db_host = env[:RAILS_DB_HOST]
        self.db_port = env[:RAILS_DB_PORT]
        self.db_user = env[:RAILS_DB_USER]
        self.db_name = env[:RAILS_DB_NAME]
      end
    end

    # A destination predating the version option falls back to the floor, so it
    # keeps running the Postgres it was created with rather than silently moving.
    def read_postgres_version
      @override.dig(:accessories, :db, :image).to_s[/:(\d+)-alpine\z/, 1] || POSTGRES_VERSIONS.first
    end

    def read_storage_options(env)
      if @override.dig(:accessories, :storage)
        image = @override.dig(:accessories, :storage, :image).to_s
        self.storage = image.start_with?("minio/") ? "minio" : "seaweedfs"
      elsif env[:MANIFOLD_SETTINGS_STORAGE_PRIMARY]
        self.storage = "s3"
        self.s3_endpoint = env[:S3_ENDPOINT]
        self.s3_region = env[:S3_REGION]
        self.s3_bucket = env[:UPLOAD_BUCKET]
        self.s3_force_path_style = env[:S3_FORCE_PATH_STYLE] == "true"
      else
        self.storage = "local"
        @uploads_volume_name = @override.dig(:servers, :web, :options, :volume)&.split(":")&.first
      end
    end

    def read_secret_values
      file = self.class.secrets_file(dest)
      return {} unless File.exist?(file)

      values = {}
      File.foreach(file) do |line|
        line = line.strip
        next if line.empty? || line.start_with?("#")
        next unless line =~ /\A([A-Z0-9_]+)=(.+)\z/

        key, value = Regexp.last_match(1), Regexp.last_match(2)
        values[key] = value unless value.start_with?("$")
      end
      values
    end

    def set_secret(file_key, value)
      field = SECRET_KEYS[file_key]
      public_send("#{field}=", value) if field
    end

    # --- override reconciliation --------------------------------------------

    def reconcile_image(h)
      if local_build?
        h[:image] = LOCAL_API_IMAGE
        h[:registry] = { server: LOCAL_REGISTRY }
        h[:builder] = {
          arch: arch,
          context: "./manifold/api",
          dockerfile: "./manifold/api/Dockerfile",
          target: "production",
        }
      else
        h[:image] = "#{GHCR_API_IMAGE}:#{image_version}"
        h[:registry] = { server: GHCR_SERVER }
        h.delete(:builder)
      end
    end

    def servers
      web = { hosts: [server_ip] }
      web[:cmd] = minio_web_cmd if minio_storage?
      web[:options] = { "network-alias": "#{svc}-api" }
      web[:options][:volume] = uploads_volume if local_storage?

      worker = { hosts: [server_ip] }
      worker[:options] = { volume: uploads_volume } if local_storage?

      { web: web, worker: worker }
    end

    def reconcile_env(h)
      clear = (h.dig(:env, :clear) || {}).dup
      (CORE_ENV_KEYS + DB_ENV_KEYS + STORAGE_ENV_KEYS).each { |k| clear.delete(k) }
      clear = core_env.merge(database_env, clear, storage_env)

      h[:env] ||= {}
      h[:env][:clear] = clear
      if s3_compatible?
        h[:env][:secret] = SECRET_LIST_S3.dup
      else
        h[:env].delete(:secret)
      end
    end

    def core_env
      env = {}
      env[:SSL_ENABLED] = "false" if ssl_disabled?
      env[:DOMAIN] = effective_domain
      env[:CLIENT_BROWSER_API_URL] = client_url
      env
    end

    def database_env
      if local_database?
        { RAILS_DB_HOST: "#{svc}-db", RAILS_CACHE_DB_HOST: "#{svc}-db", PGHOST: "#{svc}-db" }
      else
        {
          RAILS_DB_HOST: db_host, RAILS_DB_PORT: db_port, RAILS_DB_USER: db_user, RAILS_DB_NAME: db_name,
          RAILS_CACHE_DB_HOST: db_host, RAILS_CACHE_DB_PORT: db_port,
          RAILS_CACHE_DB_USER: db_user, RAILS_CACHE_DB_NAME: "#{db_name}_cache",
          PGHOST: db_host, PGPORT: db_port, PGUSER: db_user,
        }
      end
    end

    def storage_env
      return {} if local_storage?

      prefixes = {
        MANIFOLD_SETTINGS_STORAGE_PRIMARY: "s3",
        MANIFOLD_SETTINGS_STORAGE_PRIMARY_PREFIX: "store",
        MANIFOLD_SETTINGS_STORAGE_CACHE_PREFIX: "cache",
        MANIFOLD_SETTINGS_STORAGE_TUS_PREFIX: "cache",
      }

      if accessory_storage?
        {
          UPLOAD_CDN_HOST: client_url, UPLOAD_USE_ASSET_CDN: "true", UPLOAD_MAPPED_HOST: client_url,
          **prefixes,
          S3_ENDPOINT: "http://#{svc}-storage:#{accessory_storage_port}", S3_FORCE_PATH_STYLE: "true",
          S3_REGION: "us-east-1", UPLOAD_BUCKET: "#{svc}-storage",
        }
      else
        {
          **prefixes,
          S3_ENDPOINT: s3_endpoint, S3_FORCE_PATH_STYLE: s3_force_path_style.to_s,
          S3_REGION: s3_region, UPLOAD_BUCKET: s3_bucket,
        }
      end
    end

    def accessory_storage_port = seaweedfs_storage? ? 8333 : 9000

    def reconcile_accessories(h)
      acc = (h[:accessories] || {}).dup
      acc.delete(:db) unless local_database?
      acc.delete(:storage) unless accessory_storage?
      acc[:db] = db_accessory if local_database?
      acc[:storage] = storage_accessory if accessory_storage?
      acc[:client] = client_accessory
      h[:accessories] = acc
    end

    def db_accessory
      {
        service: "#{svc}-db",
        image: postgres_image,
        host: server_ip,
        env: {
          clear: { POSTGRES_USER: "manifold", POSTGRES_DB: "manifold_production" },
          secret: ["POSTGRES_PASSWORD"],
        },
        directories: ["data:#{postgres_data_mount}"],
        options: { "shm-size": "2g" },
      }
    end

    def storage_accessory
      seaweedfs_storage? ? seaweedfs_accessory : minio_accessory
    end

    # The entrypoint writes s3.json from the injected S3_* secrets at boot and
    # creates the bucket, so credentials never land in a committed file.
    def seaweedfs_accessory
      {
        service: "#{svc}-storage",
        image: SEAWEEDFS_IMAGE,
        host: server_ip,
        proxy: {
          host: effective_domain,
          app_port: 8333,
          path_prefixes: ["/#{svc}-storage"],
          strip_path_prefix: false,
          healthcheck: { path: "/healthz" },
        },
        env: {
          clear: { UPLOAD_BUCKET: "#{svc}-storage" },
          secret: %w[S3_ACCESS_KEY_ID S3_SECRET_ACCESS_KEY],
        },
        files: [".kamal/seaweedfs/entrypoint.sh:/etc/seaweedfs/entrypoint.sh"],
        directories: ["data:/data"],
        options: { entrypoint: "/bin/sh" },
        cmd: "/etc/seaweedfs/entrypoint.sh",
      }
    end

    def minio_accessory
      {
        service: "#{svc}-storage",
        image: MINIO_IMAGE,
        host: server_ip,
        proxy: {
          host: effective_domain,
          app_port: 9000,
          path_prefixes: ["/#{svc}-storage"],
          strip_path_prefix: false,
          healthcheck: { path: "/minio/health/live" },
        },
        options: { publish: "9001:9001" },
        cmd: 'server /data --console-address ":9001"',
        env: { secret: %w[MINIO_ROOT_USER MINIO_ROOT_PASSWORD] },
        directories: ["data:/data"],
      }
    end

    def client_accessory
      client = {
        service: "#{svc}-client",
        image: local_build? ? LOCAL_CLIENT_IMAGE : "#{GHCR_CLIENT_IMAGE}:#{image_version}",
        host: server_ip,
        proxy: { host: effective_domain }.tap { |p| p[:ssl] = false if ssl_disabled? },
        env: { clear: client_env },
      }
      client
    end

    def client_env
      env = { DOMAIN: effective_domain }
      env[:SSL_ENABLED] = "false" if ssl_disabled?
      env.merge(
        CLIENT_URL: client_url,
        CLIENT_BROWSER_API_URL: client_url,
        CLIENT_BROWSER_API_CABLE_URL: client_url,
        CLIENT_SERVER_API_URL: "http://#{svc}-api:3011",
      )
    end

    def minio_web_cmd
      'bash -c "bin/ensure-bucket && bin/ensure-db && bin/rails manifold:upgrade && exec bin/puma -C config/puma.rb"'
    end

    def uploads_volume = "#{uploads_volume_name}:/srv/app/public/system"

    # --- secrets serialization ----------------------------------------------

    def secrets_content
      lines = secrets_header
      lines << "SECRET_KEY_BASE=#{secret_key_base}"
      lines << ""
      lines << "RAILS_SECRET_KEY=$SECRET_KEY_BASE"
      lines.concat(database_secrets)
      lines.concat(storage_secrets)
      "#{lines.join("\n")}\n"
    end

    def database_secrets
      if local_database?
        [
          "", "POSTGRES_PASSWORD=#{postgres_password}", "",
          "RAILS_DB_PASS=$POSTGRES_PASSWORD",
          "RAILS_CACHE_DB_PASS=$POSTGRES_PASSWORD",
          "PGPASSWORD=$POSTGRES_PASSWORD",
        ]
      else
        [
          "", "RAILS_DB_PASS=#{db_password}",
          "RAILS_CACHE_DB_PASS=$RAILS_DB_PASS",
          "PGPASSWORD=$RAILS_DB_PASS",
        ]
      end
    end

    def storage_secrets
      if minio_storage?
        [
          "", "MINIO_ROOT_USER=manifold", "MINIO_ROOT_PASSWORD=#{minio_root_password}", "",
          "S3_ACCESS_KEY_ID=$MINIO_ROOT_USER",
          "S3_SECRET_ACCESS_KEY=$MINIO_ROOT_PASSWORD",
        ]
      elsif s3_compatible?
        [
          "", "S3_ACCESS_KEY_ID=#{s3_access_key_id}",
          "S3_SECRET_ACCESS_KEY=#{s3_secret_access_key}",
        ]
      else
        []
      end
    end

    def secrets_header
      [
        "# Manifold Deployment Secrets for '#{dest}' — generated by bin/deploy configure",
        "# Regenerate with: bin/deploy configure -d #{dest}",
        "# Supports $VAR and $(command) substitution, so derived values are set automatically.",
        "",
      ]
    end

    def header
      <<~HEADER.chomp
        # =============================================================================
        # Instance-specific overrides for '#{dest}' — generated by bin/deploy configure
        # =============================================================================
        #
        # This file deep-merges on top of config/deploy.yml.
        # Regenerate with: bin/deploy configure -d #{dest}
        #
        # All kamal commands require -d #{dest}:
        #   kamal setup  -d #{dest}
        #   kamal deploy -d #{dest}
        #
        # Secrets: .kamal/secrets.#{dest}
        # =============================================================================
      HEADER
    end
  end
end
