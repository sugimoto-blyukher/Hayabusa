# frozen_string_literal: true

require_relative "../math"

module Hayabusa
  module Renderer
    class AmbientLight
      attr_accessor :color, :intensity

      def initialize(color: [0.2, 0.2, 0.2], intensity: 1.0)
        @color = color
        @intensity = intensity.to_f
      end

      def effective_color
        i = @intensity
        [@color[0].to_f * i, @color[1].to_f * i, @color[2].to_f * i]
      end
    end

    class DirectionalLight
      attr_reader :direction
      attr_accessor :color, :intensity

      def initialize(direction: Math::Vector3.new(0.5, 1.0, 0.8), color: [1.0, 1.0, 1.0], intensity: 1.0)
        self.direction = direction
        @color = color
        @intensity = intensity.to_f
      end

      # Stores a normalized vector pointing toward the light source.
      def direction=(vec)
        raise ArgumentError, "directional light direction must not be zero length" if vec.length_sq == 0.0

        @direction = vec.normalize
      end
    end

    module SceneLighting
      UBO_BYTE_SIZE = 112

      module_function

      # Packs SceneUBO matching std140 layout in shaders/mesh3d.{vert,frag}:
      # viewProj (64B) + lightDir (16B: xyz, intensity) + lightColor (16B: rgb, lit) + ambientColor (16B: rgb, 0)
      def pack_ubo(view_proj_mat4, directional_light:, ambient_light:, lit: true)
        dir = directional_light.direction
        lc = directional_light.color
        ac = ambient_light.effective_color
        lit_flag = lit ? 1.0 : 0.0

        view_proj_mat4.pack_f32 + [
          dir.x, dir.y, dir.z, directional_light.intensity.to_f,
          lc[0].to_f, lc[1].to_f, lc[2].to_f, lit_flag,
          ac[0].to_f, ac[1].to_f, ac[2].to_f, 0.0
        ].pack("e12")
      end
    end
  end
end
