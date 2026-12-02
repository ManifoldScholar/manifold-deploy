require_relative "../test_helper"

class ConfigTest < Minitest::Test
  Config = Manifold::Config

  # -- predicates ------------------------------------------------------------

  def test_image_predicates
    assert build_config(image_source: "build").local_build?
    refute build_config(image_source: "build").prebuilt?
    assert build_config(image_source: "prebuilt").prebuilt?
  end

  def test_database_predicates
    assert build_config(database: "local").local_database?
    refute build_config(database: "local").external_database?
    assert build_config(database: "external").external_database?
  end

  def test_storage_predicates
    assert build_config(storage: "local").local_storage?
    assert build_config(storage: "seaweedfs").seaweedfs_storage?
    assert build_config(storage: "minio").minio_storage?
    assert build_config(storage: "s3").s3_storage?
    assert build_config(storage: "seaweedfs").accessory_storage?
    assert build_config(storage: "minio").accessory_storage?
    refute build_config(storage: "s3").accessory_storage?
    assert build_config(storage: "seaweedfs").s3_compatible?
    assert build_config(storage: "minio").s3_compatible?
    assert build_config(storage: "s3").s3_compatible?
    refute build_config(storage: "local").s3_compatible?
  end

  def test_ssl_disabled_tracks_domain
    assert build_config(domain: "").ssl_disabled?
    assert build_config(domain: nil).ssl_disabled?
    refute build_config(domain: "x.example.com").ssl_disabled?
  end

  # -- derived values --------------------------------------------------------

  def test_derived_values_without_ssl
    c = build_config(dest: "staging", server_ip: "203.0.113.9", domain: "")
    assert_equal "manifold-staging", c.svc
    assert_equal "203.0.113.9", c.effective_domain
    assert_equal "http://203.0.113.9", c.client_url
    assert_equal "manifold-staging-uploads:/srv/app/public/system", c.send(:uploads_volume)
  end

  def test_derived_values_with_ssl
    c = build_config(server_ip: "203.0.113.9", domain: "m.example.com")
    assert_equal "m.example.com", c.effective_domain
    assert_equal "https://m.example.com", c.client_url
  end

  def test_host_reads_ssh_user_from_base
    with_tmp_root do
      host, user, dest = build_config(server_ip: "203.0.113.9").host
      assert_equal "203.0.113.9", host
      assert_equal "root", user
      assert_equal "production", dest
    end
  end

  # -- override reconciliation ----------------------------------------------

  def test_prebuilt_image_sets_ghcr_reference_without_builder
    h = build_config(image_source: "prebuilt", image_version: "v10").to_override
    assert_equal "#{Config::GHCR_API_IMAGE}:v10", h[:image]
    assert_equal Config::GHCR_SERVER, h.dig(:registry, :server)
    refute h.key?(:builder)
  end

  def test_build_image_sets_builder_and_registry
    h = build_config(image_source: "build", arch: "arm64").to_override
    assert_equal Config::LOCAL_API_IMAGE, h[:image]
    assert_equal Config::LOCAL_REGISTRY, h.dig(:registry, :server)
    assert_equal "arm64", h.dig(:builder, :arch)
  end

  def test_local_storage_mounts_uploads_volume
    h = build_config(storage: "local").to_override
    assert_includes h.dig(:servers, :web, :options, :volume), "uploads"
    assert_includes h.dig(:servers, :worker, :options, :volume), "uploads"
  end

  def test_new_local_destination_uses_namespaced_uploads_volume
    c = build_config(dest: "staging", storage: "local")
    assert_equal "manifold-staging-uploads", c.uploads_volume_name
    assert_includes c.to_override.dig(:servers, :web, :options, :volume), "manifold-staging-uploads:"
  end

  def test_new_uploads_volume_name_round_trips
    with_tmp_root do
      build_config(dest: "prod", storage: "local").write
      assert_equal "manifold-prod-uploads", Config.load("prod").uploads_volume_name
    end
  end

  # An established destination keeps whatever volume its deploy file already
  # names, so a redeploy never remounts an empty volume and orphans uploads.
  def test_existing_uploads_volume_name_is_preserved
    with_tmp_root do
      legacy = build_config(dest: "prod", storage: "local")
      legacy.instance_variable_set(:@uploads_volume_name, "prod-uploads")
      legacy.write
      assert_equal "prod-uploads", Config.load("prod").uploads_volume_name
    end
  end

  # -- postgres version ------------------------------------------------------

  def test_new_local_destination_defaults_to_17
    c = build_config(database: "local")
    assert_equal "17", c.postgres_version
    db = c.to_override.dig(:accessories, :db)
    assert_equal "#{Config::POSTGRES_IMAGE}:17-alpine", db[:image]
    assert_equal ["data:/var/lib/postgresql/data"], db[:directories]
  end

  def test_postgres_18_uses_parent_data_mount
    db = build_config(database: "local", postgres_version: "18").to_override.dig(:accessories, :db)
    assert_equal "#{Config::POSTGRES_IMAGE}:18-alpine", db[:image]
    assert_equal ["data:/var/lib/postgresql"], db[:directories]
  end

  def test_postgres_17_keeps_legacy_data_mount
    db = build_config(database: "local", postgres_version: "17").to_override.dig(:accessories, :db)
    assert_equal ["data:/var/lib/postgresql/data"], db[:directories]
  end

  def test_postgres_version_round_trips
    with_tmp_root do
      build_config(dest: "prod", database: "local", postgres_version: "17").write
      assert_equal "17", Config.load("prod").postgres_version
    end
  end

  # A legacy destination on the stock postgres image reads back as its version
  # and keeps the legacy mount, so a redeploy doesn't relocate its data dir.
  def test_legacy_postgres_image_is_preserved
    with_tmp_root do
      File.write(Config.deploy_file("legacy"), <<~YAML)
        servers:
          web:
            hosts: ["203.0.113.1"]
        accessories:
          db:
            image: postgres:15-alpine
      YAML
      c = Config.load("legacy")
      assert_equal "15", c.postgres_version
      assert_equal ["data:/var/lib/postgresql/data"], c.to_override.dig(:accessories, :db, :directories)
    end
  end

  def test_minio_storage_sets_web_cmd_and_no_volume
    h = build_config(storage: "minio", minio_root_password: "x").to_override
    assert_includes h.dig(:servers, :web, :cmd), "ensure-bucket"
    refute h.dig(:servers, :web, :options).key?(:volume)
  end

  def test_seaweedfs_env_and_accessory
    h = build_config(storage: "seaweedfs", s3_access_key_id: "AK", s3_secret_access_key: "SK").to_override
    clear = h.dig(:env, :clear)
    assert_equal "s3", clear[:MANIFOLD_SETTINGS_STORAGE_PRIMARY]
    assert_equal "http://manifold-production-storage:8333", clear[:S3_ENDPOINT]
    assert_equal "manifold-production-storage", clear[:UPLOAD_BUCKET]
    assert_equal Config::SECRET_LIST_S3, h.dig(:env, :secret)

    storage = h.dig(:accessories, :storage)
    assert_equal Config::SEAWEEDFS_IMAGE, storage[:image]
    assert_equal 8333, storage.dig(:proxy, :app_port)
    assert_equal %w[S3_ACCESS_KEY_ID S3_SECRET_ACCESS_KEY], storage.dig(:env, :secret)
    assert_includes storage[:files].first, "seaweedfs/entrypoint.sh"
  end

  def test_seaweedfs_secrets_are_literal
    out = build_config(storage: "seaweedfs", s3_access_key_id: "AK", s3_secret_access_key: "SK").send(:secrets_content)
    assert_includes out, "S3_ACCESS_KEY_ID=AK"
    assert_includes out, "S3_SECRET_ACCESS_KEY=SK"
  end

  def test_s3_env_and_secret_list_present_for_s3
    h = build_config(
      storage: "s3", s3_endpoint: "https://s3.example.com",
      s3_region: "us-west-2", s3_bucket: "bkt", s3_force_path_style: true
    ).to_override
    clear = h.dig(:env, :clear)
    assert_equal "s3", clear[:MANIFOLD_SETTINGS_STORAGE_PRIMARY]
    assert_equal "https://s3.example.com", clear[:S3_ENDPOINT]
    assert_equal "bkt", clear[:UPLOAD_BUCKET]
    assert_equal Config::SECRET_LIST_S3, h.dig(:env, :secret)
  end

  def test_no_secret_list_for_local_storage
    h = build_config(storage: "local").to_override
    refute h[:env].key?(:secret)
  end

  def test_accessories_present_per_variant
    local = build_config(database: "local", storage: "local").to_override[:accessories]
    assert local.key?(:db)
    assert local.key?(:client)
    refute local.key?(:storage)

    minio = build_config(database: "external", storage: "minio",
                         db_host: "db", minio_root_password: "x").to_override[:accessories]
    refute minio.key?(:db)
    assert minio.key?(:storage)
  end

  # Switching a destination off a backend must strip the keys that backend owned.
  def test_switching_storage_strips_stale_keys
    c = build_config(
      storage: "s3", s3_endpoint: "https://s3.example.com",
      s3_region: "us-east-1", s3_bucket: "bkt", s3_force_path_style: false,
      s3_access_key_id: "ak", s3_secret_access_key: "sk"
    )
    c.to_override # materialize the s3 override once
    c.storage = "local"
    h = c.to_override
    clear = h.dig(:env, :clear)
    Config::STORAGE_ENV_KEYS.each { |k| refute clear.key?(k), "stale #{k}" }
    refute h[:accessories].key?(:storage)
    refute h[:env].key?(:secret)
  end

  def test_switching_database_strips_stale_keys
    c = build_config(database: "external", db_host: "db.example.com",
                     db_port: "5432", db_user: "manifold", db_name: "manifold_production",
                     db_password: "pw")
    c.to_override
    c.database = "local"
    c.postgres_password = "pgpw"
    h = c.to_override
    clear = h.dig(:env, :clear)
    refute clear.key?(:RAILS_DB_PORT)
    assert_equal "manifold-production-db", clear[:RAILS_DB_HOST]
    assert h[:accessories].key?(:db)
  end

  def test_unmanaged_env_keys_are_preserved
    c = build_config
    c.instance_variable_get(:@override)[:env] = { clear: { CUSTOM_KEY: "keep-me" } }
    assert_equal "keep-me", c.to_override.dig(:env, :clear, :CUSTOM_KEY)
  end

  # -- secrets serialization -------------------------------------------------

  def test_local_db_secrets_derive_from_postgres_password
    out = build_config(database: "local", postgres_password: "secretpw").send(:secrets_content)
    assert_includes out, "POSTGRES_PASSWORD=secretpw"
    assert_includes out, "RAILS_DB_PASS=$POSTGRES_PASSWORD"
    assert_includes out, "PGPASSWORD=$POSTGRES_PASSWORD"
  end

  def test_external_db_secrets_use_db_password
    out = build_config(database: "external", db_host: "db", db_password: "dbpw").send(:secrets_content)
    assert_includes out, "RAILS_DB_PASS=dbpw"
    refute_includes out, "POSTGRES_PASSWORD="
  end

  def test_minio_secrets_derive_s3_keys
    out = build_config(storage: "minio", minio_root_password: "mpw").send(:secrets_content)
    assert_includes out, "MINIO_ROOT_PASSWORD=mpw"
    assert_includes out, "S3_ACCESS_KEY_ID=$MINIO_ROOT_USER"
  end

  def test_s3_secrets_are_literal
    out = build_config(storage: "s3", s3_endpoint: "e", s3_region: "r", s3_bucket: "b",
                       s3_access_key_id: "AK", s3_secret_access_key: "SK").send(:secrets_content)
    assert_includes out, "S3_ACCESS_KEY_ID=AK"
    assert_includes out, "S3_SECRET_ACCESS_KEY=SK"
  end

  def test_read_secret_values_ignores_references_and_comments
    with_tmp_root do
      File.write(Config.secrets_file("production"), <<~SECRETS)
        # a comment
        SECRET_KEY_BASE=literal
        RAILS_SECRET_KEY=$SECRET_KEY_BASE

        PGPASSWORD=$RAILS_DB_PASS
      SECRETS
      values = Config.new("production").secrets
      assert_equal({ "SECRET_KEY_BASE" => "literal" }, values)
    end
  end

  # -- round-trip across the variant matrix ---------------------------------

  def test_round_trip_prebuilt_local_local
    assert_round_trip(
      server_ip: "203.0.113.1", domain: "m.example.com",
      image_source: "prebuilt", image_version: "v10",
      database: "local", storage: "local",
      postgres_password: "pgpw"
    ) do |c|
      assert_equal "203.0.113.1", c.server_ip
      assert_equal "m.example.com", c.domain
      assert c.prebuilt?
      assert_equal "v10", c.image_version
      assert c.local_database?
      assert c.local_storage?
      assert_equal "pgpw", c.postgres_password
    end
  end

  def test_round_trip_build_external_s3
    assert_round_trip(
      server_ip: "203.0.113.2", domain: "", arch: "arm64",
      image_source: "build",
      database: "external", db_host: "db.example.com", db_port: "6432",
      db_user: "appuser", db_name: "appdb", db_password: "dbpw",
      storage: "s3", s3_endpoint: "https://s3.example.com", s3_region: "us-west-2",
      s3_bucket: "bkt", s3_force_path_style: true,
      s3_access_key_id: "AK", s3_secret_access_key: "SK"
    ) do |c|
      assert c.local_build?
      assert_equal "arm64", c.arch
      assert c.ssl_disabled?
      assert c.external_database?
      assert_equal "db.example.com", c.db_host
      assert_equal "6432", c.db_port
      assert_equal "appdb", c.db_name
      assert_equal "dbpw", c.db_password
      assert c.s3_storage?
      assert_equal "https://s3.example.com", c.s3_endpoint
      assert_equal "bkt", c.s3_bucket
      assert_equal true, c.s3_force_path_style
      assert_equal "AK", c.s3_access_key_id
    end
  end

  def test_round_trip_prebuilt_local_seaweedfs
    assert_round_trip(
      server_ip: "203.0.113.4", domain: "m.example.com",
      image_source: "prebuilt", image_version: "v10",
      database: "local", storage: "seaweedfs",
      postgres_password: "pgpw", s3_access_key_id: "AK", s3_secret_access_key: "SK"
    ) do |c|
      assert c.seaweedfs_storage?
      assert c.accessory_storage?
      assert_equal "AK", c.s3_access_key_id
      assert_equal "SK", c.s3_secret_access_key
    end
  end

  def test_round_trip_prebuilt_local_minio
    assert_round_trip(
      server_ip: "203.0.113.3", domain: "m.example.com",
      image_source: "prebuilt", image_version: "v10",
      database: "local", storage: "minio",
      postgres_password: "pgpw", minio_root_password: "mpw"
    ) do |c|
      assert c.minio_storage?
      assert c.local_database?
      assert_equal "mpw", c.minio_root_password
    end
  end

  private

  def assert_round_trip(dest: "production", **opts)
    with_tmp_root do
      build_config(dest: dest, **opts).write
      yield Config.load(dest)
    end
  end
end
