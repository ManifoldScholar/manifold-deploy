require_relative "../../test_helper"

class RemoteTest < Minitest::Test
  def setup
    @cmd = Manifold::Commands::Remote.new
  end

  def test_execs_ssh_with_user_host_and_command
    captured = nil
    Manifold::Config.stub(:resolve_host, ["host", "deployer", "prod"]) do
      @cmd.stub(:exec, ->(*args) { captured = args }) do
        capture_io { @cmd.call(cmd: %w[ls -la], destination: "prod") }
      end
    end

    assert_equal ["ssh", "deployer@host", "ls", "-la"], captured
  end

  def test_empty_command_errors_and_exits
    Manifold::Config.stub(:resolve_host, ["host", "deployer", "prod"]) do
      assert_raises(SystemExit) do
        capture_io { @cmd.call(cmd: [], destination: "prod") }
      end
    end
  end
end
