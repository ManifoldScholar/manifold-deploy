require "shellwords"

module Manifold
  module Commands
    class Status < Manifold::Command
      desc "Show containers, volumes, and disk usage for a destination"

      def call(**options)
        host, ssh_user, dest = resolve_host!(options[:destination])
        config = Config.load(dest)

        dest_arg = Shellwords.escape(dest)
        accessory_filters = config.accessories.keys
          .map { |a| "--filter name=#{Shellwords.escape("manifold-#{dest}-#{a}")}" }
          .join(" ")
        vol_arg = Shellwords.escape(config.uploads_volume_name)

        data_dirs = config.accessories.select { |_, cfg| cfg["directories"] }
          .keys.map { |a| "manifold-#{dest}-#{a}" }
        disk = data_dirs.empty? ? %(echo "No data directories") :
          %(du -sh #{Shellwords.join(data_dirs)} 2>/dev/null || echo "No data directories")

        ssh_exec! host, ssh_user, <<~BASH
          echo "=== Containers (app) ==="
          docker ps -a --filter label=service=manifold-api --filter label=destination=#{dest_arg} --format 'table {{.Names}}\t{{.Status}}\t{{.Image}}'

          echo ""
          echo "=== Containers (accessories) ==="
          docker ps -a #{accessory_filters} --format 'table {{.Names}}\t{{.Status}}\t{{.Image}}'

          echo ""
          echo "=== Volumes ==="
          docker volume ls --filter name=#{vol_arg} --format 'table {{.Name}}\t{{.Driver}}'

          echo ""
          echo "=== Disk (data directories) ==="
          #{disk}

          echo ""
          echo "=== kamal-proxy ==="
          if docker ps --filter name=kamal-proxy --format '{{.Names}}' | grep -q kamal-proxy; then
            docker exec kamal-proxy kamal-proxy status 2>/dev/null || echo "kamal-proxy running (status command not available)"
          else
            echo "kamal-proxy is not running"
          fi
        BASH
      end
    end
  end
end
