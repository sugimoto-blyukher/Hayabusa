# frozen_string_literal: true

require_relative "../math"

module Hayabusa
  module Renderer
    class Material
      VALID_SHADINGS = %i[diffuse unlit].freeze
      VALID_BLEND_MODES = %i[opaque alpha add sub].freeze
      PUSH_CONSTANT_BYTE_SIZE = 96

      attr_accessor :shading, :color, :texture, :sampler_key, :blend_mode

      def initialize(
        shading: :diffuse,
        color: [1.0, 1.0, 1.0, 1.0],
        texture: nil,
        sampler_key: nil,
        blend_mode: :opaque
      )
        unless VALID_SHADINGS.include?(shading)
          raise ArgumentError, "invalid shading: #{shading.inspect}"
        end
        unless VALID_BLEND_MODES.include?(blend_mode)
          raise ArgumentError, "invalid blend_mode: #{blend_mode.inspect}"
        end
        unless color.is_a?(Array) && color.length == 4
          raise ArgumentError, "color must be a 4-element Array [r, g, b, a]"
        end

        @shading = shading
        @color = color
        @texture = texture
        @sampler_key = sampler_key
        @blend_mode = blend_mode
      end

      def transparent?
        @blend_mode != :opaque || @color[3].to_f < 1.0
      end

      def effective_blend_mode
        return :alpha if @blend_mode == :opaque && @color[3].to_f < 1.0

        @blend_mode
      end

      def lit_factor
        @shading == :diffuse ? 1.0 : 0.0
      end

      # Packs PushConstants matching shaders/mesh3d.vert:
      # model (64B) + baseColor (16B) + materialParams (16B: lit_factor, 0, 0, 0)
      def pack_push_constants(model_mat4)
        model_mat4.pack_f32 + [
          @color[0].to_f, @color[1].to_f, @color[2].to_f, @color[3].to_f,
          lit_factor, 0.0, 0.0, 0.0
        ].pack("e8")
      end
    end
  end
end
