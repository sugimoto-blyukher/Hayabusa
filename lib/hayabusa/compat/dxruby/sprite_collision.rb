# frozen_string_literal: true

require_relative "../../collision"

module Hayabusa
  module Compat
    module SpriteCollision
      protected

      def collision_shapes
        return [] if vanished? || !collision_enable

        shapes = collision || (image && [0, 0, image.width - 1, image.height - 1])
        return [] unless shapes && !shapes.empty?

        shapes = [shapes] unless shapes.first.is_a?(Array)
        shapes.map { |shape| world_shape(shape) }
      end

      private

      def collides_with?(other)
        targets = other.collision_shapes
        return false if targets.empty?

        collision_shapes.any? do |shape|
          targets.any? { |target| intersects_shape?(shape, target) }
        end
      end

      def world_shape(shape)
        sx = collision_sync ? scale_x || 1 : 1
        sy = collision_sync ? scale_y || 1 : 1
        degrees = collision_sync ? angle || 0 : 0
        radians = Math.deg_to_rad(degrees)
        cos = ::Math.cos(radians)
        sin = ::Math.sin(radians)
        cos, sin = cos.round, sin.round if (degrees % 90).zero?
        cx = center_x || 0
        cy = center_y || 0
        transform = lambda do |px, py|
          dx = (px - cx) * sx
          dy = (py - cy) * sy
          Math::Vector2.new(origin_x + cx + dx * cos - dy * sin, origin_y + cy + dx * sin + dy * cos)
        end

        case shape.length
        when 2
          point = transform.call(*shape)
          Math::AABB2.new(point.x, point.y, point.x, point.y)
        when 3
          raise NotImplementedError, "non-uniform circle scaling" unless sx.abs == sy.abs

          center = transform.call(shape[0], shape[1])
          Collision::Circle.new(center.x, center.y, shape[2] * sx.abs)
        when 4
          x1, y1, x2, y2 = shape
          a = transform.call(x1, y1)
          b = transform.call(x2, y2)
          if degrees % 90 == 0 || a == b
            left, right = [a.x, b.x].minmax
            top, bottom = [a.y, b.y].minmax
            return Math::AABB2.new(left, top, right, bottom)
          end
          [a, transform.call(x2, y1), b, transform.call(x1, y2)]
        when 6
          shape.each_slice(2).map { |px, py| transform.call(px, py) }
        else
          raise ArgumentError, "invalid sprite collision shape"
        end
      end

      def intersects_shape?(a, b)
        return Collision::NarrowPhase.intersects?(a, b) unless a.is_a?(Array) || b.is_a?(Array)

        a, b = b, a unless a.is_a?(Array)
        axes = projection_axes(a)
        if b.is_a?(Collision::Circle)
          center = b.center
          nearest = a.min_by { |point| (point - center).length_sq }
          axes << (nearest - center).normalize
        else
          b = corners(b) if b.is_a?(Math::AABB2)
          axes.concat(projection_axes(b))
        end
        # Convex polygons intersect when their projections overlap on every separating axis.
        axes.all? do |axis|
          min_a, max_a = project(a, axis)
          min_b, max_b = project(b, axis)
          min_a <= max_b + Math::EPSILON && min_b <= max_a + Math::EPSILON
        end
      end

      def corners(box)
        [Math::Vector2.new(box.min_x, box.min_y), Math::Vector2.new(box.max_x, box.min_y),
         Math::Vector2.new(box.max_x, box.max_y), Math::Vector2.new(box.min_x, box.max_y)]
      end

      def projection_axes(points)
        axes = []
        points.each_with_index do |point, index|
          edge = point - points[index - 1]
          next if edge.length_sq.zero?

          axes << Math::Vector2.new(-edge.y, edge.x).normalize
        end
        # A collapsed polygon needs an axis along its segment as well as its normal.
        return [Math::Vector2.new(1, 0), Math::Vector2.new(0, 1)] if axes.empty?

        normal = axes.first
        axes << Math::Vector2.new(normal.y, -normal.x) if axes.all? { |axis| normal.cross(axis).abs < Math::EPSILON }
        axes
      end

      def project(shape, axis)
        if shape.is_a?(Collision::Circle)
          center = shape.center.dot(axis)
          [center - shape.radius, center + shape.radius]
        else
          shape.map { |point| point.dot(axis) }.minmax
        end
      end
    end
  end
end
