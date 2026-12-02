require "dry/cli"
require_relative "config"
require_relative "ui"

module Manifold
  class Command < Dry::CLI::Command
    option :destination, aliases: ["-d"], desc: "Deployment destination"

    private

    # All Kamal invocations route through the wrapper, never bare `kamal`
    def kamal_bin
      File.join(Config.root, "bin", "kamal")
    end

    def kamal_exec(*args)
      exec(kamal_bin, *args)
    end

    def kamal_system(*args)
      system(kamal_bin, *args)
    end

    # --skip-push makes Kamal pull the published image for prebuilt destinations
    def kamal_deploy!(subcommand, destination)
      unless destination && Config.exist?(destination)
        UI.error "No configuration for destination '#{destination}'. Run: bin/deploy configure -d #{destination}"
        exit 1
      end

      args = [subcommand, "-d", destination]
      args << "--skip-push" if Config.load(destination).prebuilt?
      kamal_exec(*args)
    end

    def resolve_host!(destination)
      unless destination
        UI.error "Missing required option: -d <destination>"
        exit 1
      end

      Config.resolve_host(destination)
    rescue => e
      UI.error e.message
      exit 1
    end

    def ssh_exec!(host, user, cmd)
      exec("ssh", "#{user}@#{host}", cmd)
    end

    def ssh_run(host, user, cmd)
      system("ssh", "#{user}@#{host}", cmd)
    end

    def ssh_capture(host, user, cmd)
      IO.popen(["ssh", "#{user}@#{host}", cmd], &:read)
    end

    def prompt
      @prompt ||= begin
        require "tty-prompt"
        TTY::Prompt.new
      end
    end
  end
end
