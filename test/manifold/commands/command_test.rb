require_relative "../../test_helper"

class CommandTest < Minitest::Test
  def setup
    @cmd = Manifold::Command.new
  end

  def test_missing_destination_errors_and_exits
    assert_raises(SystemExit) do
      capture_io { @cmd.send(:resolve_host!, nil) }
    end
  end

  def test_delegates_to_config_resolve_host
    Manifold::Config.stub(:resolve_host, ["host", "deployer", "prod"]) do
      assert_equal ["host", "deployer", "prod"], @cmd.send(:resolve_host!, "prod")
    end
  end

  def test_resolve_errors_are_reported_and_exit
    raiser = ->(*) { raise "boom" }
    Manifold::Config.stub(:resolve_host, raiser) do
      assert_raises(SystemExit) do
        capture_io { @cmd.send(:resolve_host!, "prod") }
      end
    end
  end
end
