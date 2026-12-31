# frozen_string_literal: true

module Hayabusa
  module Resource
    # Base error for resource loading, handle usage, and lifecycle violations.
    class ResourceError < StandardError; end

    # Raised when a resource cannot fit within configured CPU/GPU memory budgets
    # after evicting all unreferenced cached entries.
    class BudgetExceededError < ResourceError; end

    # Raised when no registered AssetLoader supports the given source and media_type.
    class LoaderNotFoundError < ResourceError; end

    # Extension boundary separating background CPU decoding from owner-thread
    # native/GPU resource realization (see docs/implementation-spec.md §7.2).
    #
    # `#realize` may return either:
    # - a Hash with `:resource` (and optional `:cpu_bytes`, `:gpu_bytes`, `:release`), or
    # - a resource object directly (optionally responding to `#cpu_bytes`, `#gpu_bytes`,
    #   `#release` or `#dispose`).
    class AssetLoader
      # Returns true when this loader can handle the source and media_type pair.
      def supports?(source, media_type)
        raise NotImplementedError, "#{self.class}#supports? must be implemented"
      end

      # Decodes source into CPU-side intermediate data.
      # May run on a worker thread; must not touch GPU/SDL objects.
      def decode(source, options = {})
        raise NotImplementedError, "#{self.class}#decode must be implemented"
      end

      # Allocates native/GPU resources from decoded data on the owner/main thread.
      def realize(decoded, context)
        raise NotImplementedError, "#{self.class}#realize must be implemented"
      end
    end
  end
end
