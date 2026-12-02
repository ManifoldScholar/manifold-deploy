require_relative "../../test_helper"

class AdminTest < Minitest::Test
  def test_builds_rails_admin_command_from_prompt_answers
    cmd = Manifold::Commands::Admin.new
    cmd.instance_variable_set(:@prompt, Manifold::FakePrompt.new(ask: ["a@b.com", "Ada", "Lovelace"]))

    captured = nil
    Manifold::Config.stub(:resolve_host, ["host", "deployer", "prod"]) do
      cmd.stub(:exec, ->(*args) { captured = args }) do
        capture_io { cmd.call(destination: "prod") }
      end
    end

    assert_equal(
      [kamal_bin, "app", "exec", "-i", "-d", "prod", "-r", "web", "--reuse",
       "bin/rails 'manifold:user:create:admin[a@b.com,Ada,Lovelace]'"],
      captured
    )
  end
end
