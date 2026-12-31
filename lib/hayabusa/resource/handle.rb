# frozen_string_literal: true

module Hayabusa
  module Resource
    # Owned reference-counted handle to a shared resource managed by ResourceManager.
    #
    # Deliberately avoids GC finalizers so Vulkan/SDL destruction never runs from
    # a finalizer thread. Always release via #dispose or ResourceManager#shutdown.
    class Handle
      attr_reader :key

      # @api private
      def initialize(manager, entry)
        @manager = manager
        @entry = entry
        @key = entry.key
        @disposed = false
      end

      def state
        @entry.state
      end

      def disposed?
        @disposed
      end

      def ready?
        !@disposed && @entry.state == :ready
      end

      def error
        @entry.error
      end

      def resource
        raise ResourceError, "Handle for #{@key.inspect} has been disposed" if @disposed

        current_state = @entry.state
        if current_state != :ready
          raise ResourceError, "Handle for #{@key.inspect} is not ready (state: #{current_state})"
        end

        @entry.resource
      end

      # Records the GPU timeline value at which this resource was last submitted.
      # Monotonically advances the shared entry's threshold so older submissions
      # cannot weaken deferred-release safety.
      def mark_used(timeline_value)
        raise ResourceError, "Handle for #{@key.inspect} has been disposed" if @disposed

        unless timeline_value.is_a?(Integer) && timeline_value >= 0
          raise ArgumentError, "timeline_value must be a non-negative Integer"
        end

        @manager.mark_entry_used(@entry, timeline_value)
        nil
      end

      # Releases this handle's single owned reference. Safe and idempotent on repeat calls.
      def dispose
        return nil if @disposed

        @disposed = true
        @manager.release_handle_entry(@entry)
        nil
      end

      # @api private
      def owned_by?(manager)
        @manager.equal?(manager)
      end

      # @api private
      def entry
        @entry
      end

      # @api private
      def mark_disposed!
        return false if @disposed

        @disposed = true
        true
      end
    end
  end
end
