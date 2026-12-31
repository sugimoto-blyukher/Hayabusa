# frozen_string_literal: true

module Hayabusa
  module Math
    class AABB2
      attr_accessor :min_x, :min_y, :max_x, :max_y

      def initialize(min_x, min_y, max_x, max_y)
        @min_x = min_x.to_f
        @min_y = min_y.to_f
        @max_x = max_x.to_f
        @max_y = max_y.to_f
      end

      def width
        @max_x - @min_x
      end

      def height
        @max_y - @min_y
      end

      def center
        Vector2.new((@min_x + @max_x) * 0.5, (@min_y + @max_y) * 0.5)
      end

      def contains_point?(x_or_point, y = nil)
        if y.nil?
          px = x_or_point.x
          py = x_or_point.y
        else
          px = x_or_point
          py = y
        end

        px >= @min_x && px <= @max_x && py >= @min_y && py <= @max_y
      end
    end

    class AABB3
      attr_accessor :min, :max

      def initialize(min, max)
        @min = min
        @max = max
      end

      def size
        @max - @min
      end

      def center
        Vector3.new(
          (@min.x + @max.x) * 0.5,
          (@min.y + @max.y) * 0.5,
          (@min.z + @max.z) * 0.5
        )
      end

      def contains_point?(point)
        point.x >= @min.x && point.x <= @max.x &&
          point.y >= @min.y && point.y <= @max.y &&
          point.z >= @min.z && point.z <= @max.z
      end
    end
  end
end
