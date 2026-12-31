# frozen_string_literal: true

module Hayabusa
  module Renderer
    # 3D mesh geometry matching shaders/mesh3d.vert:
    # pos(vec3) + normal(vec3) + uv(vec2) = 8 floats = 32 bytes per vertex.
    class MeshData
      FLOATS_PER_VERTEX = 8
      VERTEX_BYTE_SIZE = FLOATS_PER_VERTEX * 4

      attr_reader :vertices, :indices

      def initialize(vertices:, indices:)
        if (vertices.length % FLOATS_PER_VERTEX) != 0
          raise ArgumentError, "vertices length must be a multiple of #{FLOATS_PER_VERTEX}"
        end

        @vertices = vertices.map(&:to_f)
        count = @vertices.length / FLOATS_PER_VERTEX

        @indices = indices.map do |idx|
          raise ArgumentError, "index must be an Integer, got #{idx.class}" unless idx.is_a?(Integer)
          if idx < 0 || idx >= count
            raise ArgumentError, "index #{idx} out of range (0...#{count})"
          end

          idx
        end
      end

      def vertex_count
        @vertices.length / FLOATS_PER_VERTEX
      end

      def index_count
        @indices.length
      end

      def triangle_count
        @indices.length / 3
      end

      def pack_vertices
        @vertices.pack("e*")
      end

      def pack_indices
        @indices.pack("V*")
      end

      # Unit cube with outward normals, per-face 0..1 UVs, and CCW winding (24 vertices, 36 indices).
      def self.cube(size: 1.0)
        h = size.to_f * 0.5
        faces = [
          # normal,         p0 (0,0),        p1 (1,0),        p2 (1,1),        p3 (0,1)
          [[0, 0, 1],  [-h, -h,  h], [ h, -h,  h], [ h,  h,  h], [-h,  h,  h]], # +Z
          [[0, 0, -1], [ h, -h, -h], [-h, -h, -h], [-h,  h, -h], [ h,  h, -h]], # -Z
          [[1, 0, 0],  [ h, -h,  h], [ h, -h, -h], [ h,  h, -h], [ h,  h,  h]], # +X
          [[-1, 0, 0], [-h, -h, -h], [-h, -h,  h], [-h,  h,  h], [-h,  h, -h]], # -X
          [[0, 1, 0],  [-h,  h,  h], [ h,  h,  h], [ h,  h, -h], [-h,  h, -h]], # +Y
          [[0, -1, 0], [-h, -h, -h], [ h, -h, -h], [ h, -h,  h], [-h, -h,  h]]  # -Y
        ]

        uvs = [[0.0, 0.0], [1.0, 0.0], [1.0, 1.0], [0.0, 1.0]]
        vertices = []
        indices = []

        faces.each_with_index do |face, face_idx|
          n = face[0]
          base = face_idx * 4
          4.times do |i|
            p = face[i + 1]
            uv = uvs[i]
            vertices.push(p[0], p[1], p[2], n[0], n[1], n[2], uv[0], uv[1])
          end
          indices.push(base, base + 1, base + 2, base, base + 2, base + 3)
        end

        new(vertices: vertices, indices: indices)
      end

      # XZ plane centered at origin with +Y normal (4 vertices, 6 indices, CCW winding).
      def self.plane(width: 1.0, depth: 1.0)
        hw = width.to_f * 0.5
        hd = depth.to_f * 0.5

        vertices = [
          -hw, 0.0, -hd,  0.0, 1.0, 0.0,  0.0, 0.0,
          -hw, 0.0,  hd,  0.0, 1.0, 0.0,  0.0, 1.0,
           hw, 0.0,  hd,  0.0, 1.0, 0.0,  1.0, 1.0,
           hw, 0.0, -hd,  0.0, 1.0, 0.0,  1.0, 0.0
        ]
        indices = [0, 1, 2, 0, 2, 3]

        new(vertices: vertices, indices: indices)
      end
    end
  end
end
