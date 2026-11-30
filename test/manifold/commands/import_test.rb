require_relative "../../test_helper"
require "shellwords"
require "tempfile"

class ImportTest < Minitest::Test
  def setup
    @cmd = Manifold::Commands::Import.new
  end

  # -- pure psql arg builders -----------------------------------------------

  def test_recreate_db_args_escape_and_flag_each_statement
    args = @cmd.send(:recreate_db_args, "primary", "primary_cache", "manifold")
    assert_includes args, "-c #{Shellwords.escape('DROP DATABASE IF EXISTS primary WITH (FORCE)')}"
    assert_includes args, "-c #{Shellwords.escape('CREATE DATABASE primary OWNER manifold')}"
    assert_includes args, "-c #{Shellwords.escape('CREATE DATABASE primary_cache OWNER manifold')}"
  end

  def test_reset_schema_args_wipe_public_schema
    args = @cmd.send(:reset_schema_args)
    assert_includes args, "-c #{Shellwords.escape('DROP SCHEMA IF EXISTS public CASCADE')}"
    assert_includes args, "-c #{Shellwords.escape('CREATE SCHEMA public')}"
  end

  # -- s3 connection resolution ---------------------------------------------

  def test_s3_connection_for_minio_targets_storage_accessory
    @cmd.instance_variable_set(:@config, build_config(storage: "minio", minio_root_password: "x"))
    @cmd.instance_variable_set(:@secrets, { "MINIO_ROOT_USER" => "u", "MINIO_ROOT_PASSWORD" => "p" })

    assert_equal ["http://manifold-production-storage:9000", "u", "p"], @cmd.send(:s3_connection)
    assert_equal "manifold-production-storage", @cmd.send(:s3_bucket)
  end

  def test_s3_connection_for_external_s3
    @cmd.instance_variable_set(:@config, build_config(storage: "s3", s3_endpoint: "https://s3.example.com", s3_bucket: "bkt"))
    @cmd.instance_variable_set(:@secrets, { "S3_ACCESS_KEY_ID" => "AK", "S3_SECRET_ACCESS_KEY" => "SK" })

    assert_equal ["https://s3.example.com", "AK", "SK"], @cmd.send(:s3_connection)
    assert_equal "bkt", @cmd.send(:s3_bucket)
  end

  # -- validation ------------------------------------------------------------

  def test_validate_local_aborts_on_missing_required_secret
    with_backup do |backup|
      with_tmp_root do
        build_config(dest: "prod", database: "local", postgres_password: "pw").write
        @cmd.instance_variable_set(:@dest, "prod")
        @cmd.instance_variable_set(:@backup_path, backup)
        @cmd.instance_variable_set(:@config, Manifold::Config.load("prod"))
        @cmd.instance_variable_set(:@secrets, {})
        assert_raises(SystemExit) { capture_io { @cmd.send(:validate_local!) } }
      end
    end
  end

  def test_validate_local_passes_with_required_secret
    with_backup do |backup|
      with_tmp_root do
        build_config(dest: "prod", database: "local", postgres_password: "pw").write
        @cmd.instance_variable_set(:@dest, "prod")
        @cmd.instance_variable_set(:@backup_path, backup)
        @cmd.instance_variable_set(:@config, Manifold::Config.load("prod"))
        @cmd.instance_variable_set(:@secrets, { "POSTGRES_PASSWORD" => "pw" })
        @cmd.send(:validate_local!)
      end
    end
  end

  # -- restore command composition ------------------------------------------

  def test_restore_local_database_recreates_and_loads_dump
    @cmd.instance_variable_set(:@config, build_config(dest: "prod", database: "local"))
    @cmd.instance_variable_set(:@host, "host")
    @cmd.instance_variable_set(:@ssh_user, "deployer")
    @cmd.instance_variable_set(:@stage, "/tmp/stage")

    calls = []
    @cmd.stub(:ssh_run, ->(_h, _u, c) { calls << c; true }) do
      capture_io { @cmd.send(:restore_local_database) }
    end

    assert(calls.any? { |c| c.include?("manifold-prod-db") })
    assert(calls.any? { |c| c.include?("psql -U manifold -d manifold_production -v ON_ERROR_STOP=1 < /tmp/stage/dump.sql") })
  end

  # -- local file restore ----------------------------------------------------

  def test_restore_local_files_targets_config_volume
    @cmd.instance_variable_set(:@config, build_config(dest: "prod", storage: "local"))
    @cmd.instance_variable_set(:@host, "host")
    @cmd.instance_variable_set(:@ssh_user, "deployer")
    @cmd.instance_variable_set(:@stage, "/tmp/stage")

    calls = []
    @cmd.stub(:ssh_run, ->(_h, _u, c) { calls << c; true }) do
      capture_io { @cmd.send(:restore_local_files) }
    end

    assert(calls.any? { |c| c.include?("-v manifold-prod-uploads:/dest") })
  end

  # -- confirmation gate -----------------------------------------------------

  def test_confirm_requires_literal_yes
    setup_confirm("no")
    assert_raises(SystemExit) { capture_io { @cmd.send(:confirm!) } }
  end

  def test_confirm_proceeds_on_yes
    setup_confirm("yes")
    capture_io { @cmd.send(:confirm!) }
  end

  private

  def setup_confirm(answer)
    @cmd.instance_variable_set(:@config, build_config(dest: "prod"))
    @cmd.instance_variable_set(:@host, "host")
    @cmd.instance_variable_set(:@dest, "prod")
    @cmd.instance_variable_set(:@backup_path, "/tmp/backup.tar")
    @cmd.instance_variable_set(:@prompt, Manifold::FakePrompt.new(ask: [answer]))
  end

  def with_backup
    Tempfile.create("backup") { |f| yield f.path }
  end
end
