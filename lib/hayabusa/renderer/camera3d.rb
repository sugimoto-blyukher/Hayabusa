# frozen_string_literal: true

require_relative "../math"

module Hayabusa
  module Renderer
    class Camera3D
      VALID_PROJECTIONS = %i[perspective orthographic].freeze

      attr_accessor :position, :target, :up, :projection, :fov_y_rad, :aspect, :near, :far, :ortho_size

      def initialize(
        position: Math::Vector3.new(0.0, 0.0, 5.0),
        target: Math::Vector3.zero,
        up: Math::Vector3.up,
        projection: :perspective,
        fov_y_rad: Math.deg_to_rad(60.0),
        aspect: 16.0 / 9.0,
        near: 0.1,
        far: 100.0,
        ortho_size: 5.0
      )
        @position = position
        @target = target
        @up = up
        @projection = projection
        @fov_y_rad = fov_y_rad.to_f
        @aspect = aspect.to_f
        @near = near.to_f
        @far = far.to_f
        @ortho_size = ortho_size.to_f
      end

      def view_matrix
        Math::Matrix4.look_at(@position, @target, @up)
      end

      def projection_matrix
        case @projection
        when :perspective
          Math::Matrix4.perspective_vulkan(@fov_y_rad, @aspect, @near, @far)
        when :orthographic
          half_h = @ortho_size * 0.5
          half_w = half_h * @aspect
          # top = +half_h, bottom = -half_h maps world +Y to Vulkan NDC -1.
          Math::Matrix4.orthographic_vulkan(-half_w, half_w, half_h, -half_h, @near, @far)
        else
          raise ArgumentError, "unsupported projection: #{@projection.inspect}"
        end
      end

      def view_projection
        projection_matrix * view_matrix
      end
    end
  end
end
