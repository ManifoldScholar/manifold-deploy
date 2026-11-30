require "shellwords"

module Manifold
  module Commands
    class Nuke < Manifold::Command
      desc "Completely remove a deployment (containers, volumes, data)"

      def call(**options)
        host, ssh_user, dest = resolve_host!(options[:destination])

        @config = Config.load(dest)
        accessories = @config.accessories.keys
        prefix = "manifold-#{dest}"
        containers = accessories.map { |a| "#{prefix}-#{a}" }
        dest_arg = Shellwords.escape(dest)
        prefix_arg = Shellwords.escape(prefix)
        volumes = [@config.uploads_volume_name, "#{dest}-uploads"].uniq

        UI.newline
        UI.warn "This will completely remove the Manifold deployment '#{dest}' from #{host}."
        UI.warn "All containers, volumes, and data directories for this destination will be deleted."
        UI.newline
        UI.warn "- This deployment uses a local database. ALL DATA WILL BE LOST." if @config.local_database?
        UI.warn "- This deployment uses a local filestore. ALL FILES WILL BE LOST." if @config.local_storage?
        UI.newline

        confirm = prompt.ask("Type 'yes' to confirm (or CTRL-C to cancel):") do |q|
          q.validate(/\Ayes\z/, "You must type 'yes' to confirm")
          q.required true
        end
        exit 1 unless confirm == "yes"

        UI.newline

        # Step 1: Try the clean kamal path (accessories first, then app)
        UI.step "Removing accessories via kamal..."
        all_ok = true
        accessories.each do |name|
          UI.info "  Removing #{name}..."
          unless system("kamal", "accessory", "remove", name, "-d", dest, "--confirmed")
            all_ok = false
          end
        end

        UI.step "Removing app via kamal..."
        unless system("kamal", "app", "remove", "-d", dest)
          all_ok = false
        end

        # Step 2: If anything failed, clean up remaining containers directly
        unless all_ok
          UI.newline
          UI.step "Kamal cleanup incomplete, removing remaining containers directly..."
          system("ssh", "#{ssh_user}@#{host}",
            "docker rm -f #{Shellwords.join(containers)} 2>/dev/null; " \
            "docker container prune -f --filter label=service=manifold-api --filter label=destination=#{dest_arg} 2>/dev/null; " \
            "true"
          )
        end

        # Step 3: Clean up volumes and data directories
        UI.newline
        UI.step "Cleaning up volumes and data directories..."
        system("ssh", "#{ssh_user}@#{host}", <<~BASH)
          docker volume rm #{Shellwords.join(volumes)} 2>/dev/null
          rm -rf #{Shellwords.join(containers)} 2>/dev/null
          true
        BASH

        # Step 4: Verify
        UI.newline
        UI.step "Verifying cleanup..."
        remaining = ssh_capture(host, ssh_user,
          "docker ps -a --format '{{.Names}}' | grep -E #{prefix_arg}"
        ).strip

        if remaining.empty?
          UI.step "Destination '#{dest}' removed."
          UI.newline
          UI.info "To redeploy: kamal setup -d #{dest}"
        else
          UI.warn "Some containers remain:"
          puts remaining
          UI.newline
          UI.info "Remove manually: ssh #{ssh_user}@#{host} \"docker rm -f #{remaining.split.join(' ')}\""
        end
      end
    end
  end
end
