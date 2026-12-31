# frozen_string_literal: true

module Hayabusa
  module Math
    class Vector3
      attr_accessor :x, :y, :z

      def initialize(x = 0.0, y = 0.0, z = 0.0)
        @x = x.to_f
        @y = y.to_f
        @z = z.to_f
      end

      def self.zero
        new(0.0, 0.0, 0.0)
      end

      def self.one
        new(1.0, 1.0, 1.0)
      end

      def self.unit_x
        new(1.0, 0.0, 0.0)
      end

      def self.unit_y
        new(0.0, 1.0, 0.0)
      end

      def self.unit_z
        new(0.0, 0.0, 1.0)
      end

      def self.up
        new(0.0, 1.0, 0.0)
      end

      # Right-handed coordinate system: camera forward is -Z.
      def self.forward
        new(0.0, 0.0, -1.0)
      end

      def +(other)
        Vector3.new(@x + other.x, @y + other.y, @z + other.z)
      end

      def -(other)
        Vector3.new(@x - other.x, @y - other.y, @z - other.z)
      end

      def -@
        Vector3.new(-@x, -@y, -@z)
      end

      def *(scalar)
        s = scalar.to_f
        Vector3.new(@x * s, @y * s, @z * s)
      end

      def /(scalar)
        s = scalar.to_f
        Vector3.new(@x / s, @y / s, @z / s)
      end

      def dot(other)
        @x * other.x + @y * other.y + @z * other.z
      end

      def cross(other)
        Vector3.new(
          @y * other.z - @z * other.y,
          @z * other.x - @x * other.z,
          @x * other.y - @y * other.x
        )
      end

      def distance(other)
        dx = @x - other.x
        dy = @y - other.y
        dz = @z - other.z
        ::Math.sqrt(dx * dx + dy * dy + dz * dz)
      end

      def length_sq
        @x * @x + @y * @y + @z * @z
      end

      def length
        ::Math.sqrt(length_sq)
      end

      def normalize
        len = length
        return Vector3.new(0.0, 0.0, 0.0) if len == 0.0

        inv = 1.0 / len
        Vector3.new(@x * inv, @y * inv, @z * inv)
      end

      def lerp(other, t)
        tf = t.to_f
        Vector3.new(
          @x + (other.x - @x) * tf,
          @y + (other.y - @y) * tf,
          @z + (other.z - @z) * tf
        )
      end

      def set!(x, y, z)
        @x = x.to_f
        @y = y.to_f
        @z = z.to_f
        self
      end

      def add!(other)
        @x += other.x
        @y += other.y
        @z += other.z
        self
      end

      def sub!(other)
        @x -= other.x
        @y -= other.y
        @z -= other.z
        self
      end

      def scale!(scalar)
        s = scalar.to_f
        @x *= s
        @y *= s
        @z *= s
        self
      end

      def normalize!
        len = length
        if len == 0.0
          @x = 0.0
          @y = 0.0
          @z = 0.0
        else
          inv = 1.0 / len
          @x *= inv
          @y *= inv
          @z *= inv
        end
        self
      end

      def to_a
        [@x, @y, @z]
      end

      def ==(other)
        other.is_a?(Vector3) && @x == other.x && @y == other.y && @z == other.z
      end

      def approx_equal?(other, eps = EPSILON)
        other.is_a?(Vector3) &&
          (@x - other.x).abs <= eps &&
          (@y - other.y).abs <= eps &&
          (@z - other.z).abs <= eps
      end
    end
  end
end
