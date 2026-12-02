module Manifold
  module Commands
    class Deploy < Manifold::Command
      desc "Zero-downtime redeploy of a destination (wraps kamal deploy)"

      def call(**options)
        kamal_deploy!("deploy", options[:destination])
      end
    end
  end
end
