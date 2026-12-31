# frozen_string_literal: true

module Hayabusa
  module Math
    EPSILON = 1e-6
    DEG_TO_RAD = ::Math::PI / 180.0
    RAD_TO_DEG = 180.0 / ::Math::PI

    module_function

    def deg_to_rad(deg)
      deg.to_f * DEG_TO_RAD
    end

    def rad_to_deg(rad)
      rad.to_f * RAD_TO_DEG
    end

    def clamp(value, min, max)
      v = value.to_f
      lo = min.to_f
      hi = max.to_f
      return lo if v < lo
      return hi if v > hi

      v
    end

    def lerp(a, b, t)
      af = a.to_f
      af + (b.to_f - af) * t.to_f
    end
  end
end

require_relative "math/vec2"
require_relative "math/vec3"
require_relative "math/vec4"
require_relative "math/quat"
require_relative "math/mat4"
require_relative "math/transform"
require_relative "math/aabb"
require_relative "math/ray"
