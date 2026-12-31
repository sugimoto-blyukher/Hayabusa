# frozen_string_literal: true

module Hayabusa
  module Math
    class Vector4
      attr_accessor :x, :y, :z, :w

      def initialize(x = 0.0, y = 0.0, z = 0.0, w = 0.0)
        @x = x.to_f
        @y = y.to_f
        @z = z.to_f
        @w = w.to_f
      end

      def +(other)
        Vector4.new(@x + other.x, @y + other.y, @z + other.z, @w + other.w)
      end

      def -(other)
        Vector4.new(@x - other.x, @y - other.y, @z - other.z, @w - other.w)
      end

      def *(scalar)
        s = scalar.to_f
        Vector4.new(@x * s, @y * s, @z * s, @w * s)
      end

      def dot(other)
        @x * other.x + @y * other.y + @z * other.z + @w * other.w
      end

      def length_sq
        @x * @x + @y * @y + @z * @z + @w * @w
      end

      def length
        ::Math.sqrt(length_sq)
      end

      def normalize
        len = length
        return Vector4.new(0.0, 0.0, 0.0, 0.0) if len == 0.0

        inv = 1.0 / len
        Vector4.new(@x * inv, @y * inv, @z * inv, @w * inv)
      end

      def set!(x, y, z, w)
        @x = x.to_f
        @y = y.to_f
        @z = z.to_f
        @w = w.to_f
        self
      end

      def to_a
        [@x, @y, @z, @w]
      end

      def pack_f32
        [@x, @y, @z, @w].pack("e4")
      end

      def ==(other)
        other.is_a?(Vector4) &&
          @x == other.x && @y == other.y && @z == other.z && @w == other.w
      end

      def approx_equal?(other, eps = EPSILON)
        other.is_a?(Vector4) &&
          (@x - other.x).abs <= eps &&
          (@y - other.y).abs <= eps &&
          (@z - other.z).abs <= eps &&
          (@w - other.w).abs <= eps
      end
    end
  end
end
