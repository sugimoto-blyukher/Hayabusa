# frozen_string_literal: true

require_relative "material"

module Hayabusa
  module Renderer
    class Sprite
      attr_accessor :texture, :x, :y, :z, :width, :height,
                    :scale_x, :scale_y, :rotation, :center_x, :center_y,
                    :uv, :color, :blend_mode, :sampler_key

      def initialize(
        texture: nil,
        x: 0.0,
        y: 0.0,
        z: 0.0,
        width: nil,
        height: nil,
        scale_x: 1.0,
        scale_y: 1.0,
        rotation: 0.0,
        center_x: nil,
        center_y: nil,
        uv: [0.0, 0.0, 1.0, 1.0],
        color: [1.0, 1.0, 1.0, 1.0],
        blend_mode: :alpha,
        sampler_key: nil
      )
        @texture = texture
        @x = x.to_f
        @y = y.to_f
        @z = z.to_f
        @width = (width.nil? ? (texture&.width || 1.0) : width).to_f
        @height = (height.nil? ? (texture&.height || 1.0) : height).to_f
        @scale_x = scale_x.to_f
        @scale_y = scale_y.to_f
        @rotation = rotation.to_f
        @center_x = (center_x.nil? ? @width * 0.5 : center_x).to_f
        @center_y = (center_y.nil? ? @height * 0.5 : center_y).to_f
        @uv = uv
        @color = color
        unless Material::VALID_BLEND_MODES.include?(blend_mode)
          raise ArgumentError, "invalid blend_mode: #{blend_mode.inspect}"
        end
        @blend_mode = blend_mode
        @sampler_key = sampler_key
      end

      # Returns [x0, y0, x1, y1, x2, y2, x3, y3] in TL, TR, BR, BL order
      # after scaling and rotating around (center_x, center_y), then translating by (x - ox, y - oy).
      def quad_positions(ox: 0.0, oy: 0.0)
        left = -@center_x * @scale_x
        right = (@width - @center_x) * @scale_x
        top = -@center_y * @scale_y
        bottom = (@height - @center_y) * @scale_y

        cos_r = ::Math.cos(@rotation)
        sin_r = ::Math.sin(@rotation)
        tx = @x - ox.to_f
        ty = @y - oy.to_f

        [
          tx + left  * cos_r - top    * sin_r, ty + left  * sin_r + top    * cos_r,
          tx + right * cos_r - top    * sin_r, ty + right * sin_r + top    * cos_r,
          tx + right * cos_r - bottom * sin_r, ty + right * sin_r + bottom * cos_r,
          tx + left  * cos_r - bottom * sin_r, ty + left  * sin_r + bottom * cos_r
        ]
      end
    end
  end
end
