# frozen_string_literal: true

module Hayabusa
  module Math
    # Column-major 4x4 matrix: element at (row, col) is stored at index col * 4 + row.
    # Uses column vectors: clip = P * V * M * position.
    class Matrix4
      SINGULAR_EPSILON = 1e-12

      attr_reader :m

      def initialize(values = nil)
        if values.nil?
          @m = [
            1.0, 0.0, 0.0, 0.0,
            0.0, 1.0, 0.0, 0.0,
            0.0, 0.0, 1.0, 0.0,
            0.0, 0.0, 0.0, 1.0
          ]
        else
          raise ArgumentError, "Matrix4 requires exactly 16 elements" unless values.length == 16

          @m = values.map(&:to_f)
        end
      end

      def self.identity
        new
      end

      def self.translation(x, y, z)
        new([
          1.0, 0.0, 0.0, 0.0,
          0.0, 1.0, 0.0, 0.0,
          0.0, 0.0, 1.0, 0.0,
          x.to_f, y.to_f, z.to_f, 1.0
        ])
      end

      def self.scaling(x, y, z)
        new([
          x.to_f, 0.0, 0.0, 0.0,
          0.0, y.to_f, 0.0, 0.0,
          0.0, 0.0, z.to_f, 0.0,
          0.0, 0.0, 0.0, 1.0
        ])
      end

      def self.rotation_x(radians)
        c = ::Math.cos(radians.to_f)
        s = ::Math.sin(radians.to_f)
        new([
          1.0, 0.0, 0.0, 0.0,
          0.0, c,   s,   0.0,
          0.0, -s,  c,   0.0,
          0.0, 0.0, 0.0, 1.0
        ])
      end

      def self.rotation_y(radians)
        c = ::Math.cos(radians.to_f)
        s = ::Math.sin(radians.to_f)
        new([
          c,   0.0, -s,  0.0,
          0.0, 1.0, 0.0, 0.0,
          s,   0.0, c,   0.0,
          0.0, 0.0, 0.0, 1.0
        ])
      end

      def self.rotation_z(radians)
        c = ::Math.cos(radians.to_f)
        s = ::Math.sin(radians.to_f)
        new([
          c,   s,   0.0, 0.0,
          -s,  c,   0.0, 0.0,
          0.0, 0.0, 1.0, 0.0,
          0.0, 0.0, 0.0, 1.0
        ])
      end

      def self.from_trs(position, rotation, scale)
        r = rotation.to_mat4.m
        sx = scale.x
        sy = scale.y
        sz = scale.z

        new([
          r[0] * sx, r[1] * sx, r[2] * sx, 0.0,
          r[4] * sy, r[5] * sy, r[6] * sy, 0.0,
          r[8] * sz, r[9] * sz, r[10] * sz, 0.0,
          position.x, position.y, position.z, 1.0
        ])
      end

      # Right-handed view matrix: +Y up, camera looks along -Z.
      def self.look_at(eye, target, up = Vector3.new(0.0, 1.0, 0.0))
        forward = target - eye
        raise ArgumentError, "eye and target must not be equal" if forward.length_sq == 0.0

        f = forward.normalize
        side = f.cross(up)
        raise ArgumentError, "up vector must not be parallel to view direction" if side.length_sq == 0.0

        s = side.normalize
        u = s.cross(f)

        new([
          s.x,         u.x,         -f.x,       0.0,
          s.y,         u.y,         -f.y,       0.0,
          s.z,         u.z,         -f.z,       0.0,
          -s.dot(eye), -u.dot(eye), f.dot(eye), 1.0
        ])
      end

      # Vulkan clip-space perspective projection:
      # - depth range [0, 1] (z = -near -> 0, z = -far -> 1)
      # - Y inversion applied once here (m[5] < 0) so viewport height stays positive.
      def self.perspective_vulkan(fov_y_rad, aspect, near, far)
        fov = fov_y_rad.to_f
        asp = aspect.to_f
        n = near.to_f
        f_far = far.to_f

        if fov <= 0.0 || asp <= 0.0 || n <= 0.0 || f_far <= n
          raise ArgumentError, "invalid perspective parameters"
        end

        focal = 1.0 / ::Math.tan(fov * 0.5)
        depth_inv = 1.0 / (n - f_far)

        new([
          focal / asp, 0.0,    0.0,                   0.0,
          0.0,         -focal, 0.0,                   0.0,
          0.0,         0.0,    f_far * depth_inv,     -1.0,
          0.0,         0.0,    f_far * n * depth_inv, 0.0
        ])
      end

      # Vulkan clip-space orthographic projection with depth [0, 1].
      # Default 2D usage (0, width, 0, height) maps (0, 0) -> (-1, -1) and (width, height) -> (+1, +1).
      def self.orthographic_vulkan(left, right, top, bottom, near = -1.0, far = 1.0)
        l = left.to_f
        r = right.to_f
        t = top.to_f
        b = bottom.to_f
        n = near.to_f
        f_far = far.to_f

        if l == r || t == b || n == f_far
          raise ArgumentError, "invalid orthographic parameters"
        end

        inv_rl = 1.0 / (r - l)
        inv_bt = 1.0 / (b - t)
        inv_nf = 1.0 / (n - f_far)

        new([
          2.0 * inv_rl,  0.0,           0.0,          0.0,
          0.0,           2.0 * inv_bt,  0.0,          0.0,
          0.0,           0.0,           inv_nf,       0.0,
          -(r + l) * inv_rl, -(b + t) * inv_bt, n * inv_nf, 1.0
        ])
      end

      def [](index)
        @m[index]
      end

      def *(other)
        Matrix4.new(multiply_arrays(@m, other.m))
      end

      def multiply!(other)
        @m = multiply_arrays(@m, other.m)
        self
      end

      def transform_point(v)
        m = @m
        x = m[0] * v.x + m[4] * v.y + m[8] * v.z + m[12]
        y = m[1] * v.x + m[5] * v.y + m[9] * v.z + m[13]
        z = m[2] * v.x + m[6] * v.y + m[10] * v.z + m[14]
        w = m[3] * v.x + m[7] * v.y + m[11] * v.z + m[15]

        if w != 0.0 && w != 1.0
          inv_w = 1.0 / w
          Vector3.new(x * inv_w, y * inv_w, z * inv_w)
        else
          Vector3.new(x, y, z)
        end
      end

      def transform_vec4(v)
        m = @m
        Vector4.new(
          m[0] * v.x + m[4] * v.y + m[8] * v.z + m[12] * v.w,
          m[1] * v.x + m[5] * v.y + m[9] * v.z + m[13] * v.w,
          m[2] * v.x + m[6] * v.y + m[10] * v.z + m[14] * v.w,
          m[3] * v.x + m[7] * v.y + m[11] * v.z + m[15] * v.w
        )
      end

      def transform_direction(v)
        m = @m
        Vector3.new(
          m[0] * v.x + m[4] * v.y + m[8] * v.z,
          m[1] * v.x + m[5] * v.y + m[9] * v.z,
          m[2] * v.x + m[6] * v.y + m[10] * v.z
        )
      end

      def transpose
        m = @m
        Matrix4.new([
          m[0], m[4], m[8],  m[12],
          m[1], m[5], m[9],  m[13],
          m[2], m[6], m[10], m[14],
          m[3], m[7], m[11], m[15]
        ])
      end

      def determinant
        m = @m
        a00 = m[0];  a01 = m[4];  a02 = m[8];  a03 = m[12]
        a10 = m[1];  a11 = m[5];  a12 = m[9];  a13 = m[13]
        a20 = m[2];  a21 = m[6];  a22 = m[10]; a23 = m[14]
        a30 = m[3];  a31 = m[7];  a32 = m[11]; a33 = m[15]

        b00 = a00 * a11 - a01 * a10
        b01 = a00 * a12 - a02 * a10
        b02 = a00 * a13 - a03 * a10
        b03 = a01 * a12 - a02 * a11
        b04 = a01 * a13 - a03 * a11
        b05 = a02 * a13 - a03 * a12
        b06 = a20 * a31 - a21 * a30
        b07 = a20 * a32 - a22 * a30
        b08 = a20 * a33 - a23 * a30
        b09 = a21 * a32 - a22 * a31
        b10 = a21 * a33 - a23 * a31
        b11 = a22 * a33 - a23 * a32

        b00 * b11 - b01 * b10 + b02 * b09 + b03 * b08 - b04 * b07 + b05 * b06
      end

      def inverse
        m = @m
        # Index aliases in column-major order matching adjugate cofactor expansion.
        b00 = m[0] * m[5] - m[1] * m[4]
        b01 = m[0] * m[6] - m[2] * m[4]
        b02 = m[0] * m[7] - m[3] * m[4]
        b03 = m[1] * m[6] - m[2] * m[5]
        b04 = m[1] * m[7] - m[3] * m[5]
        b05 = m[2] * m[7] - m[3] * m[6]
        b06 = m[8] * m[13] - m[9] * m[12]
        b07 = m[8] * m[14] - m[10] * m[12]
        b08 = m[8] * m[15] - m[11] * m[12]
        b09 = m[9] * m[14] - m[10] * m[13]
        b10 = m[9] * m[15] - m[11] * m[13]
        b11 = m[10] * m[15] - m[11] * m[14]

        det = b00 * b11 - b01 * b10 + b02 * b09 + b03 * b08 - b04 * b07 + b05 * b06
        raise ZeroDivisionError, "Matrix4 is singular and cannot be inverted" if det.abs < SINGULAR_EPSILON

        inv_det = 1.0 / det
        Matrix4.new([
          (m[5] * b11 - m[6] * b10 + m[7] * b09) * inv_det,
          (m[2] * b10 - m[1] * b11 - m[3] * b09) * inv_det,
          (m[13] * b05 - m[14] * b04 + m[15] * b03) * inv_det,
          (m[10] * b04 - m[9] * b05 - m[11] * b03) * inv_det,
          (m[6] * b08 - m[4] * b11 - m[7] * b07) * inv_det,
          (m[0] * b11 - m[2] * b08 + m[3] * b07) * inv_det,
          (m[14] * b02 - m[12] * b05 - m[15] * b01) * inv_det,
          (m[8] * b05 - m[10] * b02 + m[11] * b01) * inv_det,
          (m[4] * b10 - m[5] * b08 + m[7] * b06) * inv_det,
          (m[1] * b08 - m[0] * b10 - m[3] * b06) * inv_det,
          (m[12] * b04 - m[13] * b02 + m[15] * b00) * inv_det,
          (m[9] * b02 - m[8] * b04 - m[11] * b00) * inv_det,
          (m[5] * b07 - m[4] * b09 - m[6] * b06) * inv_det,
          (m[0] * b09 - m[1] * b07 + m[2] * b06) * inv_det,
          (m[13] * b01 - m[12] * b03 - m[14] * b00) * inv_det,
          (m[8] * b03 - m[9] * b01 + m[10] * b00) * inv_det
        ])
      end

      def to_a
        @m.dup
      end

      def pack_f32
        @m.pack("e16")
      end

      def ==(other)
        other.is_a?(Matrix4) && @m == other.m
      end

      def approx_equal?(other, eps = EPSILON)
        return false unless other.is_a?(Matrix4)

        16.times do |i|
          return false if (@m[i] - other.m[i]).abs > eps
        end
        true
      end

      private

      def multiply_arrays(a, b)
        out = Array.new(16, 0.0)
        4.times do |col|
          b0 = b[col * 4]
          b1 = b[col * 4 + 1]
          b2 = b[col * 4 + 2]
          b3 = b[col * 4 + 3]
          4.times do |row|
            out[col * 4 + row] = a[row] * b0 + a[4 + row] * b1 + a[8 + row] * b2 + a[12 + row] * b3
          end
        end
        out
      end
    end
  end
end
