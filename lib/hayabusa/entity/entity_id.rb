# frozen_string_literal: true

module Hayabusa
  module Entity
    # Immutable generational identifier for an entity slot.
    # Slot reuse increments generation so stale references fail liveness checks.
    class EntityId
      attr_reader :index, :generation

      def initialize(index, generation)
        unless index.is_a?(Integer) && index >= 0
          raise ArgumentError, "index must be a non-negative Integer"
        end
        unless generation.is_a?(Integer) && generation >= 0
          raise ArgumentError, "generation must be a non-negative Integer"
        end

        @index = index
        @generation = generation
        freeze
      end

      def ==(other)
        other.is_a?(EntityId) && @index == other.index && @generation == other.generation
      end

      def <=>(other)
        return nil unless other.is_a?(EntityId)

        [@index, @generation] <=> [other.index, other.generation]
      end

      alias eql? ==

      def hash
        [@index, @generation].hash
      end

      def to_s
        "EntityId(#{@index}:#{@generation})"
      end

      def inspect
        "#<Hayabusa::Entity::EntityId index=#{@index} generation=#{@generation}>"
      end
    end
  end
end
