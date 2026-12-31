# frozen_string_literal: true

module Hayabusa
  module Math
    class Quaternion
      attr_accessor :x, :y, :z, :w

      def initialize(x = 0.0, y = 0.0, z = 0.0, w = 1.0)
        @x = x.to_f
        @y = y.to_f
        @z = z.to_f
        @w = w.to_f
      end

      def self.identity
        new(0.0, 0.0, 0.0, 1.0)
      end

      def self.from_axis_angle(axis, radians)
        len = axis.length
        raise ArgumentError, "axis must be non-zero" if len == 0.0

        half = radians.to_f * 0.5
        s = ::Math.sin(half) / len
        new(axis.x * s, axis.y * s, axis.z * s, ::Math.cos(half))
      end

      # YXZ intrinsic order (q = q_y * q_x * q_z): yaw around +Y, pitch around +X, roll around +Z.
      def self.from_euler(pitch_x, yaw_y, roll_z)
        hx = pitch_x.to_f * 0.5
        hy = yaw_y.to_f * 0.5
        hz = roll_z.to_f * 0.5

        sx = ::Math.sin(hx)
        cx = ::Math.cos(hx)
        sy = ::Math.sin(hy)
        cy = ::Math.cos(hy)
        sz = ::Math.sin(hz)
        cz = ::Math.cos(hz)

        new(
          cy * sx * cz + sy * cx * sz,
          sy * cx * cz - cy * sx * sz,
          cy * cx * sz - sy * sx * cz,
          cy * cx * cz + sy * sx * sz
        )
      end

      def *(other)
        Quaternion.new(
          @w * other.x + @x * other.w + @y * other.z - @z * other.y,
          @w * other.y - @x * other.z + @y * other.w + @z * other.x,
          @w * other.z + @x * other.y - @y * other.x + @z * other.w,
          @w * other.w - @x * other.x - @y * other.y - @z * other.z
        )
      end

      def length_sq
        @x * @x + @y * @y + @z * @z + @w * @w
      end

      def length
        ::Math.sqrt(length_sq)
      end

      def normalize
        len = length
        return Quaternion.identity if len == 0.0

        inv = 1.0 / len
        Quaternion.new(@x * inv, @y * inv, @z * inv, @w * inv)
      end

      def normalize!
        len = length
        if len == 0.0
          @x = 0.0
          @y = 0.0
          @z = 0.0
          @w = 1.0
        else
          inv = 1.0 / len
          @x *= inv
          @y *= inv
          @z *= inv
          @w *= inv
        end
        self
      end

      def conjugate
        Quaternion.new(-@x, -@y, -@z, @w)
      end

      def inverse
        lsq = length_sq
        return Quaternion.identity if lsq == 0.0

        inv = 1.0 / lsq
        Quaternion.new(-@x * inv, -@y * inv, -@z * inv, @w * inv)
      end

      def rotate_vec3(v)
        # v' = v + w * t + cross(q_xyz, t), where t = 2 * cross(q_xyz, v).
        tx = 2.0 * (@y * v.z - @z * v.y)
        ty = 2.0 * (@z * v.x - @x * v.z)
        tz = 2.0 * (@x * v.y - @y * v.x)

        Vector3.new(
          v.x + @w * tx + (@y * tz - @z * ty),
          v.y + @w * ty + (@z * tx - @x * tz),
          v.z + @w * tz + (@x * ty - @y * tx)
        )
      end

      def slerp(other, t)
        a = normalize
        b = other.normalize
        dot = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w

        # Flip sign to follow the shortest arc on the unit hypersphere.
        if dot < 0.0
          b = Quaternion.new(-b.x, -b.y, -b.z, -b.w)
          dot = -dot
        end

        tf = t.to_f
        if dot > 1.0 - EPSILON
          return Quaternion.new(
            a.x + (b.x - a.x) * tf,
            a.y + (b.y - a.y) * tf,
            a.z + (b.z - a.z) * tf,
            a.w + (b.w - a.w) * tf
          ).normalize!
        end

        theta_0 = ::Math.acos(Math.clamp(dot, -1.0, 1.0))
        sin_theta_0 = ::Math.sin(theta_0)
        theta = theta_0 * tf
        sin_theta = ::Math.sin(theta)

        s0 = ::Math.cos(theta) - dot * sin_theta / sin_theta_0
        s1 = sin_theta / sin_theta_0

        Quaternion.new(
          s0 * a.x + s1 * b.x,
          s0 * a.y + s1 * b.y,
          s0 * a.z + s1 * b.z,
          s0 * a.w + s1 * b.w
        )
      end

      def to_mat4
        q = normalize
        xx = q.x * q.x
        yy = q.y * q.y
        zz = q.z * q.z
        xy = q.x * q.y
        xz = q.x * q.z
        yz = q.y * q.z
        wx = q.w * q.x
        wy = q.w * q.y
        wz = q.w * q.z

        Matrix4.new([
          1.0 - 2.0 * (yy + zz), 2.0 * (xy + wz),       2.0 * (xz - wy),       0.0,
          2.0 * (xy - wz),       1.0 - 2.0 * (xx + zz), 2.0 * (yz + wx),       0.0,
          2.0 * (xz + wy),       2.0 * (yz - wx),       1.0 - 2.0 * (xx + yy), 0.0,
          0.0,                   0.0,                   0.0,                   1.0
        ])
      end

      def to_a
        [@x, @y, @z, @w]
      end

      def ==(other)
        other.is_a?(Quaternion) &&
          @x == other.x && @y == other.y && @z == other.z && @w == other.w
      end

      def approx_equal?(other, eps = EPSILON)
        other.is_a?(Quaternion) &&
          (@x - other.x).abs <= eps &&
          (@y - other.y).abs <= eps &&
          (@z - other.z).abs <= eps &&
          (@w - other.w).abs <= eps
      end
    end
  end
end
