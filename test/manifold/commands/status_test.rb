require_relative "../../test_helper"

class StatusTest < Minitest::Test
  def test_builds_status_script_scoped_to_destination
    cmd = Manifold::Commands::Status.new
    captured = nil
    Manifold::Config.stub(:resolve_host, ["host", "deployer", "prod"]) do
      cmd.stub(:ssh_exec!, ->(_h, _u, script) { captured = script }) do
        capture_io { cmd.call(destination: "prod") }
      end
    end

    assert_includes captured, "--filter name=prod"
    assert_includes captured, "manifold-prod-*"
    assert_includes captured, "kamal-proxy"
  end
end
