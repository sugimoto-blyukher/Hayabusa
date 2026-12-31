# frozen_string_literal: true

module Hayabusa
  module Collision
    class BroadPhase
      def update(_entries)
        raise NotImplementedError, "#{self.class}#update must be implemented"
      end

      def candidate_pairs
        raise NotImplementedError, "#{self.class}#candidate_pairs must be implemented"
      end

      def query_aabb(_aabb)
        raise NotImplementedError, "#{self.class}#query_aabb must be implemented"
      end

      def query_ray(_ray, max_distance: Float::INFINITY)
        raise NotImplementedError, "#{self.class}#query_ray must be implemented"
      end
    end

    # Simple O(n^2) broad phase intended for small MVP scenes.
    # Can be swapped out for spatial hashing or sweep-and-prune later.
    class NaiveBroadPhase < BroadPhase
      def initialize
        @items = []
      end

      def update(entries)
        @items = entries.map { |entry| [entry, extract_aabb(entry.shape)] }
        self
      end

      def candidate_pairs
        pairs = []
        count = @items.length

        i = 0
        while i < count
          entry_a, aabb_a = @items[i]
          j = i + 1
          while j < count
            entry_b, aabb_b = @items[j]
            if same_dimension_aabb?(aabb_a, aabb_b) && aabb_overlaps?(aabb_a, aabb_b)
              cmp = entry_a.id <=> entry_b.id
              if cmp.nil?
                raise ArgumentError, "incomparable collider IDs: #{entry_a.id.inspect} and #{entry_b.id.inspect}"
              end

              pairs << (cmp <= 0 ? [entry_a, entry_b] : [entry_b, entry_a])
            end
            j += 1
          end
          i += 1
        end

        pairs
      end

      def query_aabb(aabb)
        results = []
        @items.each do |entry, bounds|
          results << entry if same_dimension_aabb?(bounds, aabb) && aabb_overlaps?(bounds, aabb)
        end
        results
      end

      def query_ray(ray, max_distance: Float::INFINITY)
        results = []
        @items.each do |entry, bounds|
          next unless ray_matches_aabb?(ray, bounds)
          next unless NarrowPhase.raycast(ray, bounds, max_distance: max_distance)

          results << entry
        end
        results
      end

      private

      def extract_aabb(shape)
        case shape
        when Math::AABB2, Math::AABB3
          shape
        when Circle, Sphere
          shape.aabb
        else
          raise ArgumentError, "unsupported collision shape: #{shape.class}"
        end
      end

      def same_dimension_aabb?(a, b)
        (a.is_a?(Math::AABB2) && b.is_a?(Math::AABB2)) ||
          (a.is_a?(Math::AABB3) && b.is_a?(Math::AABB3))
      end

      def aabb_overlaps?(a, b)
        if a.is_a?(Math::AABB2)
          NarrowPhase.intersects_aabb2_aabb2?(a, b, include_boundary: true)
        else
          NarrowPhase.intersects_aabb3_aabb3?(a, b, include_boundary: true)
        end
      end

      def ray_matches_aabb?(ray, aabb)
        (ray.is_a?(Ray2D) && aabb.is_a?(Math::AABB2)) ||
          (ray.is_a?(Math::Ray) && aabb.is_a?(Math::AABB3))
      end
    end
  end
end
