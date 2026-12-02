require "minitest/autorun"
require "minitest/mock"
require "fileutils"
require "tmpdir"
require "stringio"

lib = File.expand_path("../lib", __dir__)
$LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)

require "manifold/cli"

module Manifold
  module TestHelpers
    # Runs the block with Config.root pointed at a throwaway directory seeded
    # with the committed base config, so every generated deploy/secrets file is
    # written and read under the tmp dir rather than polluting the repo.
    def with_tmp_root
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        FileUtils.mkdir_p(File.join(dir, ".kamal"))
        FileUtils.cp(
          File.join(Manifold::Config.root, "config/deploy.yml"),
          File.join(dir, "config/deploy.yml")
        )
        Manifold::Config.stub(:root, dir) { yield dir }
      end
    end

    # Path commands shell out to for Kamal (the patched wrapper), resolved the
    # same way Command#kamal_bin does so it tracks a stubbed Config.root.
    def kamal_bin
      File.join(Manifold::Config.root, "bin", "kamal")
    end

    # True if any captured call is a Kamal wrapper invocation with the given args.
    def kamal_call?(calls, *args)
      calls.any? { |c| c.first.to_s.end_with?("bin/kamal") && c.drop(1) == args }
    end

    # Builds a Config with sensible defaults, overridable per variant.
    def build_config(dest: "production", **opts)
      defaults = {
        server_ip: "203.0.113.5", domain: "", arch: "amd64",
        image_source: "prebuilt", image_version: "v10",
        database: "local", storage: "local",
        secret_key_base: "a" * 128, postgres_password: "pgpw",
      }
      Manifold::Config.new(dest).tap do |c|
        defaults.merge(opts).each { |k, v| c.public_send("#{k}=", v) }
      end
    end
  end

  # Stand-in for TTY::Prompt that replays scripted answers in call order, so
  # wizard and confirmation flows run without a terminal.
  class FakePrompt
    def initialize(ask: [], select: [], yes: [])
      @ask = ask.dup
      @select = select.dup
      @yes = yes.dup
    end

    def ask(*_args, **_kwargs)
      yield FakeQuestion.new if block_given?
      @ask.shift
    end

    # Mirrors tty-prompt, which treats an integer-like String default as a
    # 1-based index and raises when comparing it numerically.
    def select(*_args, default: nil, **_kwargs)
      raise ArgumentError, "integer-like String default #{default.inspect} must be an index" if default.is_a?(String) && default =~ /\A\d+\z/

      @select.shift
    end

    def yes?(*_args, **_kwargs)
      @yes.shift
    end
  end

  class FakeQuestion
    def validate(*) = nil
    def required(*) = nil
  end
end

class Minitest::Test
  include Manifold::TestHelpers
end
