require_relative "../../test_helper"

class ConfigureTest < Minitest::Test
  def setup
    @cmd = Manifold::Commands::Configure.new
  end

  def test_fresh_prebuilt_local_local_wizard
    @cmd.instance_variable_set(:@prompt, Manifold::FakePrompt.new(
      ask: ["203.0.113.9", "", "10"],
      select: %w[prebuilt local 17 local],
      yes: [true]
    ))

    config = nil
    with_tmp_root do
      capture_io { @cmd.call(destination: "prod") }
      assert File.exist?(Manifold::Config.deploy_file("prod"))
      assert File.exist?(Manifold::Config.secrets_file("prod"))
      config = Manifold::Config.load("prod")
    end

    assert_equal "203.0.113.9", config.server_ip
    assert config.ssl_disabled?
    assert config.prebuilt?
    assert_equal "v10", config.image_version
    assert config.local_database?
    assert config.local_storage?
    assert_equal 128, config.secret_key_base.length
    refute_empty config.postgres_password
  end

  def test_fresh_external_db_and_s3_storage_wizard
    @cmd.instance_variable_set(:@prompt, Manifold::FakePrompt.new(
      ask: ["203.0.113.9", "m.example.com", "v10",
            "db.example.com", "6432", "appuser", "appdb",
            "https://s3.example.com", "us-west-2", "bkt",
            "dbpw", "AKID", "SECRETKEY"],
      select: %w[prebuilt external s3],
      yes: [true, true]
    ))

    config = nil
    with_tmp_root do
      capture_io { @cmd.call(destination: "prod") }
      config = Manifold::Config.load("prod")
    end

    assert config.external_database?
    assert_equal "db.example.com", config.db_host
    assert_equal "6432", config.db_port
    assert_equal "appdb", config.db_name
    assert_equal "dbpw", config.db_password
    assert config.s3_storage?
    assert_equal "https://s3.example.com", config.s3_endpoint
    assert_equal "bkt", config.s3_bucket
    assert_equal true, config.s3_force_path_style
    assert_equal "AKID", config.s3_access_key_id
    assert_equal "SECRETKEY", config.s3_secret_access_key
  end

  def test_fresh_seaweedfs_storage_wizard
    @cmd.instance_variable_set(:@prompt, Manifold::FakePrompt.new(
      ask: ["203.0.113.9", "m.example.com", "v10"],
      select: %w[prebuilt local 17 seaweedfs],
      yes: [true]
    ))

    config = nil
    with_tmp_root do
      capture_io { @cmd.call(destination: "prod") }
      config = Manifold::Config.load("prod")
    end

    assert config.seaweedfs_storage?
    assert config.to_override[:accessories].key?(:storage)
    refute_empty config.s3_access_key_id
    refute_empty config.s3_secret_access_key
  end

  def test_editing_legacy_minio_destination_preserves_backend
    @cmd.instance_variable_set(:@prompt, Manifold::FakePrompt.new(
      ask: ["203.0.113.5", "m.example.com", "v10"],
      select: %w[prebuilt local 17]
    ))

    config = nil
    out = nil
    with_tmp_root do
      build_config(dest: "prod", domain: "m.example.com", database: "local",
                   storage: "minio", postgres_password: "pgpw", minio_root_password: "mpw").write
      out, = capture_io { @cmd.call(destination: "prod") }
      config = Manifold::Config.load("prod")
    end

    assert config.minio_storage?
    assert config.to_override[:accessories].key?(:storage)
    assert_equal "mpw", config.minio_root_password
    assert_includes out, "MinIO"
  end

  def test_regenerate_without_saved_settings_aborts
    @cmd.instance_variable_set(:@prompt, Manifold::FakePrompt.new)
    with_tmp_root do
      assert_raises(SystemExit) do
        capture_io { @cmd.call(destination: "ghost", regenerate: true) }
      end
    end
  end

  def test_regenerate_rewrites_from_saved_settings_without_prompts
    @cmd.instance_variable_set(:@prompt, Manifold::FakePrompt.new)
    with_tmp_root do
      build_config(dest: "prod", database: "local", storage: "local").write
      capture_io { @cmd.call(destination: "prod", regenerate: true) }
      assert File.exist?(Manifold::Config.deploy_file("prod"))
      reloaded = Manifold::Config.load("prod")
      assert reloaded.local_database?
    end
  end
end
