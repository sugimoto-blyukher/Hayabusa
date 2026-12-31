# frozen_string_literal: true

module Hayabusa
  module Math
    class Vector2
      attr_accessor :x, :y

      def initialize(x = 0.0, y = 0.0)
        @x = x.to_f
        @y = y.to_f
      end

      def +(other)
        Vector2.new(@x + other.x, @y + other.y)
      end

      def -(other)
        Vector2.new(@x - other.x, @y - other.y)
      end

      def -@
        Vector2.new(-@x, -@y)
      end

      def *(scalar)
        s = scalar.to_f
        Vector2.new(@x * s, @y * s)
      end

      def /(scalar)
        s = scalar.to_f
        Vector2.new(@x / s, @y / s)
      end

      def dot(other)
        @x * other.x + @y * other.y
      end

      # 2D cross product (z-component of 3D cross product).
      def cross(other)
        @x * other.y - @y * other.x
      end

      def length_sq
        @x * @x + @y * @y
      end

      def length
        ::Math.sqrt(length_sq)
      end

      def normalize
        len = length
        return Vector2.new(0.0, 0.0) if len == 0.0

        inv = 1.0 / len
        Vector2.new(@x * inv, @y * inv)
      end

      def lerp(other, t)
        tf = t.to_f
        Vector2.new(@x + (other.x - @x) * tf, @y + (other.y - @y) * tf)
      end

      def set!(x, y)
        @x = x.to_f
        @y = y.to_f
        self
      end

      def add!(other)
        @x += other.x
        @y += other.y
        self
      end

      def sub!(other)
        @x -= other.x
        @y -= other.y
        self
      end

      def scale!(scalar)
        s = scalar.to_f
        @x *= s
        @y *= s
        self
      end

      def normalize!
        len = length
        if len == 0.0
          @x = 0.0
          @y = 0.0
        else
          inv = 1.0 / len
          @x *= inv
          @y *= inv
        end
        self
      end

      def to_a
        [@x, @y]
      end

      def ==(other)
        other.is_a?(Vector2) && @x == other.x && @y == other.y
      end

      def approx_equal?(other, eps = EPSILON)
        other.is_a?(Vector2) &&
          (@x - other.x).abs <= eps &&
          (@y - other.y).abs <= eps
      end
    end
  end
end
