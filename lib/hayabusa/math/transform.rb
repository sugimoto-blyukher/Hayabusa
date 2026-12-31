# frozen_string_literal: true

module Hayabusa
  module Math
    class Transform
      attr_accessor :position, :rotation, :scale

      def initialize(
        position: Vector3.zero,
        rotation: Quaternion.identity,
        scale: Vector3.one
      )
        @position = position
        @rotation = rotation
        @scale = scale
      end

      def to_mat4
        Matrix4.from_trs(@position, @rotation, @scale)
      end
    end
  end
end
