# frozen_string_literal: true

module Hayabusa
  module Collision
    Hit2D = Struct.new(:distance, :point, :normal, keyword_init: true)
    Hit3D = Struct.new(:distance, :point, :normal, keyword_init: true)

    class Circle
      attr_reader :x, :y, :radius

      def initialize(x, y, radius)
        r = radius.to_f
        raise ArgumentError, "circle radius must be finite and positive" unless r.finite? && r > 0.0

        @x = x.to_f
        @y = y.to_f
        @radius = r
      end

      def center
        Math::Vector2.new(@x, @y)
      end

      def aabb
        Math::AABB2.new(@x - @radius, @y - @radius, @x + @radius, @y + @radius)
      end

      def ==(other)
        other.is_a?(Circle) && @x == other.x && @y == other.y && @radius == other.radius
      end
    end

    class Sphere
      attr_reader :center, :radius

      def initialize(center, radius)
        r = radius.to_f
        raise ArgumentError, "sphere radius must be finite and positive" unless r.finite? && r > 0.0

        @center = center.dup
        @radius = r
      end

      def aabb
        Math::AABB3.new(
          Math::Vector3.new(@center.x - @radius, @center.y - @radius, @center.z - @radius),
          Math::Vector3.new(@center.x + @radius, @center.y + @radius, @center.z + @radius)
        )
      end

      def ==(other)
        other.is_a?(Sphere) && @center == other.center && @radius == other.radius
      end
    end

    class Ray2D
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
