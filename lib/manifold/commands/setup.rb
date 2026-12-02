module Manifold
  module Commands
    class Setup < Manifold::Command
      desc "First-time provision and deploy of a destination (wraps kamal setup)"

      def call(**options)
        kamal_deploy!("setup", options[:destination])
      end
    end
  end
end
