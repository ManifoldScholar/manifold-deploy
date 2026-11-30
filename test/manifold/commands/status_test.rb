require_relative "../../test_helper"
require "shellwords"

class StatusTest < Minitest::Test
  def run_status(dest, config)
    cmd = Manifold::Commands::Status.new
    script = nil
    with_tmp_root do
      config.write
      cmd.stub(:ssh_exec!, ->(_h, _u, s) { script = s }) do
        capture_io { cmd.call(destination: dest) }
      end
    end
    script
  end

  def local_config(dest = "prod")
    build_config(dest: dest, database: "local", storage: "local")
  end

  def test_app_containers_filtered_by_destination_label
    script = run_status("prod", local_config)
    assert_includes script, "--filter label=service=manifold-api"
    assert_includes script, "--filter label=destination=prod"
  end

  def test_accessories_filtered_by_exact_name_not_substring
    script = run_status("prod", local_config)
    assert_includes script, "--filter name=manifold-prod-client"
    assert_includes script, "--filter name=manifold-prod-db"
    refute_includes script, "--filter name=prod"
    refute_includes script, "manifold-prod-*"
  end

  def test_disk_lists_explicit_data_directories
    script = run_status("prod", local_config)
    assert_includes script, "du -sh"
    assert_includes script, "manifold-prod-db"
    refute_includes script, "manifold-prod-*"
  end

  def test_external_db_and_s3_have_no_data_directories
    config = build_config(dest: "prod", database: "external", db_host: "db", db_password: "pw",
                          storage: "s3", s3_endpoint: "e", s3_region: "r", s3_bucket: "b",
                          s3_access_key_id: "ak", s3_secret_access_key: "sk")
    script = run_status("prod", config)
    assert_includes script, "No data directories"
  end

  def test_volumes_filtered_by_uploads_volume_name
    script = run_status("prod", local_config)
    assert_includes script, "docker volume ls --filter name=manifold-prod-uploads"
  end

  def test_destination_is_shell_escaped
    script = run_status("ev;il", local_config("ev;il"))
    refute_includes script, "destination=ev;il"
    assert_includes script, "destination=#{Shellwords.escape('ev;il')}"
  end
end
