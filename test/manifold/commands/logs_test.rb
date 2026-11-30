require_relative "../../test_helper"
require "shellwords"

class LogsTest < Minitest::Test
  def setup
    @cmd = Manifold::Commands::Logs.new
  end

  def run_logs(container:, flags: [])
    captured = nil
    Manifold::Config.stub(:resolve_host, ["host", "deployer", "prod"]) do
      @cmd.stub(:ssh_exec!, ->(_h, _u, script) { captured = script }) do
        capture_io { @cmd.call(container: container, flags: flags, destination: "prod") }
      end
    end
    captured
  end

  def test_named_accessory_containers_use_prefix
    assert_includes run_logs(container: "client"), "echo manifold-prod-client"
    assert_includes run_logs(container: "db"), "echo manifold-prod-db"
    assert_includes run_logs(container: "proxy"), "echo kamal-proxy"
  end

  def test_api_resolves_web_role_by_label
    script = run_logs(container: "api")
    assert_includes script, "label=destination=prod"
    assert_includes script, "label=role=web"
  end

  def test_flags_default_to_tail_and_follow
    assert_includes run_logs(container: "client"), "docker logs $CONTAINER_NAME --tail 100 -f"
  end

  def test_explicit_flags_override_default
    assert_includes run_logs(container: "client", flags: %w[--tail 50]), "docker logs $CONTAINER_NAME --tail 50"
  end

  def test_flags_are_shell_escaped
    script = run_logs(container: "client", flags: ["--tail", "50; rm -rf /"])
    refute_includes script, "50; rm -rf /"
    assert_includes script, Shellwords.escape("50; rm -rf /")
  end

  def test_passthrough_container_is_shell_escaped
    script = run_logs(container: "foo; rm -rf /")
    refute_includes script, "echo foo; rm -rf /"
    assert_includes script, Shellwords.escape("foo; rm -rf /")
  end
end
