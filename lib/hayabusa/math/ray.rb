# frozen_string_literal: true

module Hayabusa
  module Math
    class Ray
      attr_reader :origin, :direction

      def initialize(origin, direction)
        raise ArgumentError, "ray direction must be non-zero" if direction.length_sq == 0.0

        @origin = origin.dup
        @direction = direction.normalize
      end

      def point_at(t)
        @origin + @direction * t
      end
    end
  end
end
