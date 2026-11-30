require_relative "../../test_helper"
require "shellwords"

class NukeTest < Minitest::Test
  def run_nuke(dest, config, system_result: true)
    cmd = Manifold::Commands::Nuke.new
    cmd.instance_variable_set(:@prompt, Manifold::FakePrompt.new(ask: ["yes"]))
    sys_calls = []
    err = nil
    with_tmp_root do
      config.write
      cmd.stub(:system, ->(*args) { sys_calls << args; system_result }) do
        cmd.stub(:ssh_capture, ->(*) { "" }) do
          _out, err = capture_io { cmd.call(destination: dest) }
        end
      end
    end
    [sys_calls, err]
  end

  def test_removes_each_accessory_and_app_via_kamal
    config = build_config(dest: "prod", database: "local", storage: "local")
    sys_calls, = run_nuke("prod", config)

    assert_includes sys_calls, ["kamal", "accessory", "remove", "db", "-d", "prod", "--confirmed"]
    assert_includes sys_calls, ["kamal", "accessory", "remove", "client", "-d", "prod", "--confirmed"]
    assert_includes sys_calls, ["kamal", "app", "remove", "-d", "prod"]
  end

  def test_warns_about_data_loss_for_local_backends
    config = build_config(dest: "prod", database: "local", storage: "local")
    _, err = run_nuke("prod", config)

    assert_includes err, "local database"
    assert_includes err, "local filestore"
  end

  def test_no_data_loss_warnings_for_external_backends
    config = build_config(dest: "prod", database: "external", db_host: "db.example.com",
                          db_password: "pw", storage: "s3", s3_endpoint: "e",
                          s3_region: "r", s3_bucket: "b", s3_access_key_id: "ak",
                          s3_secret_access_key: "sk")
    _, err = run_nuke("prod", config)

    refute_includes err, "ALL DATA WILL BE LOST"
    refute_includes err, "ALL FILES WILL BE LOST"
  end

  def test_falls_back_to_direct_cleanup_when_kamal_fails
    config = build_config(dest: "prod", database: "local", storage: "local")
    sys_calls, = run_nuke("prod", config, system_result: false)

    assert(sys_calls.any? { |c| c.first == "ssh" && c.last.include?("docker rm -f") })
  end

  def test_aborts_without_running_anything_when_not_confirmed
    cmd = Manifold::Commands::Nuke.new
    cmd.instance_variable_set(:@prompt, Manifold::FakePrompt.new(ask: ["no"]))
    sys_calls = []
    with_tmp_root do
      build_config(dest: "prod", database: "local", storage: "local").write
      cmd.stub(:system, ->(*args) { sys_calls << args; true }) do
        cmd.stub(:ssh_capture, ->(*) { "" }) do
          assert_raises(SystemExit) { capture_io { cmd.call(destination: "prod") } }
        end
      end
    end
    assert_empty sys_calls
  end

  def test_remote_cleanup_escapes_destination
    config = build_config(dest: "ev;il", database: "local", storage: "local")
    sys_calls, = run_nuke("ev;il", config)
    remote = sys_calls.select { |c| c.first == "ssh" }.map(&:last).join("\n")

    refute_includes remote, "manifold-ev;il-db"
    assert_includes remote, Shellwords.escape("manifold-ev;il-db")
  end

  def test_removes_both_namespaced_and_legacy_uploads_volumes
    config = build_config(dest: "prod", database: "local", storage: "local")
    sys_calls, = run_nuke("prod", config)
    remote = sys_calls.select { |c| c.first == "ssh" }.map(&:last).join("\n")

    assert_includes remote, "docker volume rm manifold-prod-uploads prod-uploads"
  end

  # Data dirs are removed by explicit accessory name, never a prefix glob, so a
  # sibling destination (e.g. staging vs staging-eu) can never be caught.
  def test_data_directory_removal_is_explicit_not_globbed
    config = build_config(dest: "prod", database: "local", storage: "local")
    sys_calls, = run_nuke("prod", config)
    remote = sys_calls.select { |c| c.first == "ssh" }.map(&:last).join("\n")

    refute_includes remote, "manifold-prod-*"
    assert_includes remote, "manifold-prod-db"
    assert_includes remote, "manifold-prod-client"
  end
end
