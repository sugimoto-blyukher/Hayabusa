# frozen_string_literal: true

module Hayabusa
  module Collision
    module NarrowPhase
      module_function

      def point_in_aabb2?(point, aabb, include_boundary: true)
        if include_boundary
          point.x >= aabb.min_x && point.x <= aabb.max_x &&
            point.y >= aabb.min_y && point.y <= aabb.max_y
        else
          point.x > aabb.min_x && point.x < aabb.max_x &&
            point.y > aabb.min_y && point.y < aabb.max_y
        end
      end

      def point_in_circle?(point, circle, include_boundary: true)
        dx = point.x - circle.x
        dy = point.y - circle.y
        dist_sq = dx * dx + dy * dy
        r_sq = circle.radius * circle.radius
        include_boundary ? dist_sq <= r_sq : dist_sq < r_sq
      end

      def point_in_aabb3?(point, aabb, include_boundary: true)
        if include_boundary
          point.x >= aabb.min.x && point.x <= aabb.max.x &&
            point.y >= aabb.min.y && point.y <= aabb.max.y &&
            point.z >= aabb.min.z && point.z <= aabb.max.z
        else
          point.x > aabb.min.x && point.x < aabb.max.x &&
            point.y > aabb.min.y && point.y < aabb.max.y &&
            point.z > aabb.min.z && point.z < aabb.max.z
        end
      end

      def point_in_sphere?(point, sphere, include_boundary: true)
        dx = point.x - sphere.center.x
        dy = point.y - sphere.center.y
        dz = point.z - sphere.center.z
        dist_sq = dx * dx + dy * dy + dz * dz
        r_sq = sphere.radius * sphere.radius
        include_boundary ? dist_sq <= r_sq : dist_sq < r_sq
      end

      def intersects_aabb2_aabb2?(a, b, include_boundary: true)
        if include_boundary
          a.min_x <= b.max_x && a.max_x >= b.min_x &&
            a.min_y <= b.max_y && a.max_y >= b.min_y
        else
          a.min_x < b.max_x && a.max_x > b.min_x &&
            a.min_y < b.max_y && a.max_y > b.min_y
        end
      end

      def intersects_circle_circle?(a, b, include_boundary: true)
        dx = a.x - b.x
        dy = a.y - b.y
        dist_sq = dx * dx + dy * dy
        r_sum = a.radius + b.radius
        r_sum_sq = r_sum * r_sum
        include_boundary ? dist_sq <= r_sum_sq : dist_sq < r_sum_sq
      end

      def intersects_circle_aabb2?(circle, aabb, include_boundary: true)
        closest_x = clamp_value(circle.x, aabb.min_x, aabb.max_x)
        closest_y = clamp_value(circle.y, aabb.min_y, aabb.max_y)
        dx = circle.x - closest_x
        dy = circle.y - closest_y
        dist_sq = dx * dx + dy * dy
        r_sq = circle.radius * circle.radius
        include_boundary ? dist_sq <= r_sq : dist_sq < r_sq
      end

      def intersects_aabb3_aabb3?(a, b, include_boundary: true)
        if include_boundary
          a.min.x <= b.max.x && a.max.x >= b.min.x &&
            a.min.y <= b.max.y && a.max.y >= b.min.y &&
            a.min.z <= b.max.z && a.max.z >= b.min.z
        else
          a.min.x < b.max.x && a.max.x > b.min.x &&
            a.min.y < b.max.y && a.max.y > b.min.y &&
            a.min.z < b.max.z && a.max.z > b.min.z
        end
      end

      def intersects_sphere_sphere?(a, b, include_boundary: true)
        dx = a.center.x - b.center.x
        dy = a.center.y - b.center.y
        dz = a.center.z - b.center.z
        dist_sq = dx * dx + dy * dy + dz * dz
        r_sum = a.radius + b.radius
        r_sum_sq = r_sum * r_sum
        include_boundary ? dist_sq <= r_sum_sq : dist_sq < r_sum_sq
      end

      def intersects_sphere_aabb3?(sphere, aabb, include_boundary: true)
        closest_x = clamp_value(sphere.center.x, aabb.min.x, aabb.max.x)
        closest_y = clamp_value(sphere.center.y, aabb.min.y, aabb.max.y)
        closest_z = clamp_value(sphere.center.z, aabb.min.z, aabb.max.z)
        dx = sphere.center.x - closest_x
        dy = sphere.center.y - closest_y
        dz = sphere.center.z - closest_z
        dist_sq = dx * dx + dy * dy + dz * dz
        r_sq = sphere.radius * sphere.radius
        include_boundary ? dist_sq <= r_sq : dist_sq < r_sq
      end

      def intersects?(shape_a, shape_b, include_boundary: true)
        case shape_a
        when Math::AABB2
          return intersects_aabb2_aabb2?(shape_a, shape_b, include_boundary: include_boundary) if shape_b.is_a?(Math::AABB2)
          return intersects_circle_aabb2?(shape_b, shape_a, include_boundary: include_boundary) if shape_b.is_a?(Circle)
        when Circle
          return intersects_circle_circle?(shape_a, shape_b, include_boundary: include_boundary) if shape_b.is_a?(Circle)
          return intersects_circle_aabb2?(shape_a, shape_b, include_boundary: include_boundary) if shape_b.is_a?(Math::AABB2)
        when Math::AABB3
          return intersects_aabb3_aabb3?(shape_a, shape_b, include_boundary: include_boundary) if shape_b.is_a?(Math::AABB3)
          return intersects_sphere_aabb3?(shape_b, shape_a, include_boundary: include_boundary) if shape_b.is_a?(Sphere)
        when Sphere
          return intersects_sphere_sphere?(shape_a, shape_b, include_boundary: include_boundary) if shape_b.is_a?(Sphere)
          return intersects_sphere_aabb3?(shape_a, shape_b, include_boundary: include_boundary) if shape_b.is_a?(Math::AABB3)
        end

        raise ArgumentError, "unsupported shape pair: #{shape_a.class} vs #{shape_b.class}"
      end

      def raycast_aabb2(ray, aabb, max_distance: Float::INFINITY)
        return nil if max_distance < 0.0

        ox = [ray.origin.x, ray.origin.y]
        dx = [ray.direction.x, ray.direction.y]
        mins = [aabb.min_x, aabb.min_y]
        maxs = [aabb.max_x, aabb.max_y]

        hit = slab_intersect(ox, dx, mins, maxs, max_distance)
        return nil unless hit

        t, normal_arr = hit
        normal = normal_arr ? Math::Vector2.new(normal_arr[0], normal_arr[1]) : -ray.direction
        Hit2D.new(distance: t, point: ray.point_at(t), normal: normal)
      end

      def raycast_circle(ray, circle, max_distance: Float::INFINITY)
        return nil if max_distance < 0.0

        oc_x = ray.origin.x - circle.x
        oc_y = ray.origin.y - circle.y
        b = oc_x * ray.direction.x + oc_y * ray.direction.y
        c = oc_x * oc_x + oc_y * oc_y - circle.radius * circle.radius

        # Origin is inside or on the circle boundary.
        if c <= 0.0
          return Hit2D.new(distance: 0.0, point: ray.origin.dup, normal: -ray.direction)
        end

        return nil if b > 0.0

        disc = b * b - c
        return nil if disc < 0.0

        t = -b - ::Math.sqrt(disc)
        return nil if t < 0.0 || t > max_distance

        point = ray.point_at(t)
        normal = (point - circle.center).normalize
        Hit2D.new(distance: t, point: point, normal: normal)
      end

      def raycast_aabb3(ray, aabb, max_distance: Float::INFINITY)
        return nil if max_distance < 0.0

        ox = [ray.origin.x, ray.origin.y, ray.origin.z]
        dx = [ray.direction.x, ray.direction.y, ray.direction.z]
        mins = [aabb.min.x, aabb.min.y, aabb.min.z]
        maxs = [aabb.max.x, aabb.max.y, aabb.max.z]

        hit = slab_intersect(ox, dx, mins, maxs, max_distance)
        return nil unless hit

        t, normal_arr = hit
        normal = normal_arr ? Math::Vector3.new(normal_arr[0], normal_arr[1], normal_arr[2]) : -ray.direction
        Hit3D.new(distance: t, point: ray.point_at(t), normal: normal)
      end

      def raycast_sphere(ray, sphere, max_distance: Float::INFINITY)
        return nil if max_distance < 0.0

        oc_x = ray.origin.x - sphere.center.x
        oc_y = ray.origin.y - sphere.center.y
        oc_z = ray.origin.z - sphere.center.z
        b = oc_x * ray.direction.x + oc_y * ray.direction.y + oc_z * ray.direction.z
        c = oc_x * oc_x + oc_y * oc_y + oc_z * oc_z - sphere.radius * sphere.radius

        # Origin is inside or on the sphere boundary.
        if c <= 0.0
          return Hit3D.new(distance: 0.0, point: ray.origin.dup, normal: -ray.direction)
        end

        return nil if b > 0.0

        disc = b * b - c
        return nil if disc < 0.0

        t = -b - ::Math.sqrt(disc)
        return nil if t < 0.0 || t > max_distance

        point = ray.point_at(t)
        normal = (point - sphere.center).normalize
        Hit3D.new(distance: t, point: point, normal: normal)
      end

      def raycast(ray, shape, max_distance: Float::INFINITY)
        case ray
        when Ray2D
          return raycast_aabb2(ray, shape, max_distance: max_distance) if shape.is_a?(Math::AABB2)
          return raycast_circle(ray, shape, max_distance: max_distance) if shape.is_a?(Circle)
        when Math::Ray
          return raycast_aabb3(ray, shape, max_distance: max_distance) if shape.is_a?(Math::AABB3)
          return raycast_sphere(ray, shape, max_distance: max_distance) if shape.is_a?(Sphere)
        end

        raise ArgumentError, "unsupported raycast combination: #{ray.class} vs #{shape.class}"
      end

      def clamp_value(value, min, max)
        return min if value < min
        return max if value > max

        value
      end
      private_class_method :clamp_value

      # Returns [t_hit, entry_normal_array] or nil.
      # entry_normal_array is nil when the ray origin starts inside the AABB.
      def slab_intersect(origin, direction, mins, maxs, max_distance)
        tmin = -Float::INFINITY
        tmax = Float::INFINITY
        hit_axis = -1
        hit_sign = 0.0

        origin.length.times do |axis|
          o = origin[axis]
          d = direction[axis]
          lo = mins[axis]
          hi = maxs[axis]

          if d == 0.0
            # Parallel ray misses if origin is outside the slab on this axis.
            return nil if o < lo || o > hi
          else
            inv_d = 1.0 / d
            t1 = (lo - o) * inv_d
            t2 = (hi - o) * inv_d
            sign = -1.0

            if t1 > t2
              t1, t2 = t2, t1
              sign = 1.0
            end

            if t1 > tmin
              tmin = t1
              hit_axis = axis
              hit_sign = sign
            end

            tmax = t2 if t2 < tmax
            return nil if tmin > tmax
          end
        end

        return nil if tmax < 0.0

        if tmin < 0.0
          # Origin is inside the box.
          return [0.0, nil]
        end

        return nil if tmin > max_distance

        normal = Array.new(origin.length, 0.0)
        normal[hit_axis] = hit_sign if hit_axis >= 0
        [tmin, normal]
      end
      private_class_method :slab_intersect
    end
  end
end
